#!/bin/bash
# What promptwatch writes for real prompts. The promptwatch-* scenarios.
#
#   promptwatch.sh events    a prompt appears, is named and clears, and a short one does
#   promptwatch.sh restart   prompts that are open at the start; IDs after a restart;
#                            `promptwatch check` and its exit codes
#   promptwatch.sh two       two prompts at once, and one more while the log is slow
#   promptwatch.sh lock      a lock and an unlock, and `check` behind a lock
#   promptwatch.sh clock     the time of day goes back while a prompt is up, and while a
#                            program runs that asks after it
#   promptwatch.sh sessions  the login window comes to the front, seen from the session
#                            behind it and from daemons
#   promptwatch.sh ends      how it ends, and that nothing is left behind
#   promptwatch.sh idle MINUTES
#                            CPU time and memory, without prompts, and then with one a
#                            minute for as long again
#   promptwatch.sh many NUMBER
#                            memory over many prompts, one right after the other
#
# start-watch.pl starts it, through LabHost, as a terminal service would.

# shellcheck source=scripts/guest/test-lib.sh
source "$(dirname "$0")/test-lib.sh"
tool=$HOME/verify-bin/promptwatch
mark="promptwatch-$(uuidgen)"
logger "$mark"

# --- Starting it ---

runs=0
launch() { # ARGUMENT...
    dir=$out/run$((runs += 1))
    mkdir -p "$dir" && : >"$dir/events"
    start open -n -W ~/verify-bin/LabHost.app --args "$PWD/scripts/guest/start-watch.pl" "$dir" "$tool" "$@"
    wait_for 15 test -s "$dir/pid" || fail "it did not start"
    pid=$(cat "$dir/pid")
}
has_ended() { [[ -s $dir/exit ]]; }
ended_with() { # SECONDS CODE
    wait_for "$1" has_ended || fail "it still runs"
    [[ $(cat "$dir/exit") == "$2" ]] || fail "exit code $(cat "$dir/exit") instead of $2"
}
group_is_empty() { ! pgrep -g "$pid" >/dev/null; }
end_watch() {
    kill -TERM -- "-$pid"
    ended_with 3 143
    wait_for 3 group_is_empty || fail "left behind: $(ps -o pid,command -g "$pid")"
}
checked() { # CODE: runs `check`, whose lines are then in $dir/events
    launch check --json
    ended_with 40 "$1"
}
# macOS remembers a refusal, and would not ask again.
forget() {
    # LabHost is known only after its first start.
    tccutil reset All co.sstools.PromptLab >/dev/null 2>&1
    tccutil reset All co.sstools.LabHost >/dev/null 2>&1
}
# On a failure too, nothing may go on.
daemons=()
end_daemons() {
    local label
    for label in ${daemons[@]+"${daemons[@]}"}; do sudo launchctl bootout "system/co.sstools.test-$label" 2>/dev/null; done
}
trap 'end_daemons; pkill -9 -x promptwatch; stop_all; forget' EXIT
forget

# --- Its lines ---

# events JQ: of all lines of this run, as an array.
events() { jq -es "$1" "$dir/events" 2>/dev/null; }
expect() { # SECONDS JQ_CONDITION WHAT
    wait_for "$1" events "$2" >/dev/null || fail "not seen: $3. Got: $(cut -c1-300 "$dir/events" | tail -5)"
    say "$3"
}
names_are() { # NAME... all events of this run
    local names
    names=$(jq -r .event "$dir/events" | xargs)
    [[ $names == "$*" ]] || fail "expected '$*', got '$names'"
    say "events: $names"
}
id_of() { events "[.[] | select(.event == \"appeared\")][$1].id" | tr -d '"'; }
number_of_events() { wc -l <"$dir/events" | tr -d ' '; }
time_of() { sed -n "$(($1 + 1))p" "$dir/times"; } # the index of the line

# When macOS logged the last prompt, in seconds since 1970.
prompt_logged() {
    log show --last 2m --info --style ndjson --predicate \
        "process == 'tccd' AND eventMessage BEGINSWITH 'AUTHREQ_PROMPTING'" |
        perl -MTime::Local -ne '
            $time = timegm($6 - 0, $5, $4, $3, $2 - 1, $1) + "0.$7" - "${8}1" * ($9 * 3600 + $10 * 60)
                if /"timestamp":"(\d+)-(\d+)-(\d+) (\d+):(\d+):(\d+)\.(\d+)([+-])(\d\d)(\d\d)"/;
            END { printf "%.3f", $time }'
}
delays() { # INDEX of the `appeared` line, with `updated` after it
    local logged
    logged=$(prompt_logged)
    say "after macOS logged the prompt: appeared $(seconds_since "$logged" "$(time_of "$1")") s, named $(seconds_since "$logged" "$(time_of $(($1 + 1)))") s"
}
seconds_since() { perl -e 'printf "%.2f", $ARGV[1] - $ARGV[0]' "$1" "$2"; }

# It has to stay out of everything that a prompt could come from.
raised_nothing() {
    log show --last boot --info --style compact --predicate \
        "(process == 'tccd' AND eventMessage BEGINSWITH 'AUTHREQ_PROMPTING') OR
         (process == 'logger' AND eventMessage CONTAINS '$mark')" |
        sed "1,/$mark/d" >"$out/prompting.log"
    ! grep -q promptwatch "$out/prompting.log" || fail "it raised a prompt"
    # Nor may it say what a window or a keychain item is called.
    ! grep -lE '"title"|PromptLab\.sample|Accessibility Access|Untitled' "$out"/run*/events || fail "a title or an item's name"
    [[ -z $(cat "$out"/run*/errors) ]] || say "stderr: $(cat "$out"/run*/errors | sort | uniq -c)"
}

usage() { # WHEN
    local footprint
    footprint=$(footprint -p "$pid" 2>/dev/null | awk '/phys_footprint:/ { print $2 $3; exit }')
    say "$1: CPU $(ps -o time= -p "$pid" | xargs), RSS $(ps -o rss= -p "$pid" | xargs) KB, footprint ${footprint:-unknown}, heap in use $(heap -s "$pid" 2>/dev/null | sed -n 's/^All zones: .*(\([0-9]* bytes\)).*/\1/p'), threads $(ps -M -p "$pid" | tail -n +2 | wc -l | xargs)"
}
camera() { start scripts/guest/promptlab.sh camera "$@"; }
none_is_up() {
    ! windows --json | jq -e 'any(.[]; .bundleID | IN("com.apple.UserNotificationCenter", "com.apple.SecurityAgent"))' >/dev/null
}
# Of two windows, one press can reach only one.
dismiss_all() {
    local tries=10
    until none_is_up; do
        ((tries-- > 0)) || fail "the prompts did not go away"
        prompt-ui dismiss
        sleep 0.7
    done
}
is_up() { windows --json | jq -e 'any(.[]; .bundleID == "com.apple.UserNotificationCenter")' >/dev/null; }

case ${1-} in
events)
    cat >"$out/hook" <<'HOOK'
#!/bin/sh
[ $# = 0 ] && exec cat >>"$(dirname "$0")/hook.jsonl"
HOOK
    chmod +x "$out/hook"
    launch watch --json --on-event "$out/hook"
    expect 5 '.[0].event == "ready"' "ready"
    camera by-tool
    expect 30 '.[1] | .event == "appeared" and .state == "visible"' "appeared"
    # shellcheck disable=SC2016  # $host is jq's
    expect 10 '.[2] | .event == "updated" and .kind == "camera" and .confidence == "certain"
        and .permission == "kTCCServiceCamera" and .accessing.name == "lab-tool"
        and .responsible.name == "LabHost" and .requesting.start != null
        and (.responsible.pid as $host | any(.accessing.parents[]; .pid == $host))' "updated, with the processes"
    delays 1
    sleep 2
    dismiss_all
    expect 5 '.[3].event == "cleared" and .[3].id == .[1].id' "cleared"
    stop "$started"
    forget

    # Answered after a second and a half.
    camera by-tool
    wait_for 30 is_up || fail "no second prompt"
    sleep 1.5
    dismiss_all
    expect 5 '[.[4:][].event] | first == "appeared" and last == "cleared"' "a short prompt appeared and cleared"
    sleep 3
    end_watch
    diff "$dir/events" "$out/hook.jsonl" || fail "the program did not get each event once"
    result="short prompt: $(events '[.[4:][].event] | join(" ")' | tr -d '"')"
    ;;

restart)
    checked 1
    names_are ready
    camera
    wait_for 30 is_up || fail "no prompt"
    start scripts/guest/promptlab.sh keychain
    wait_for 30 pgrep -xq SecurityAgent
    sleep 3
    launch watch --json
    expect 5 '[.[:3][].event] == ["appeared", "appeared", "ready"] and .[2].complete == null' "two prompts, and then ready"
    expect 15 'any(.[]; .event == "updated" and .kind == "keychain") and any(.[]; .event == "updated" and .kind == "camera")' "both named"
    first=$(id_of 0) second=$(id_of 1)
    kill -KILL -- "-$pid"
    ended_with 3 137
    launch watch --json --interval 2
    expect 5 '[.[:3][].event] == ["appeared", "appeared", "ready"]' "both again after a restart"
    [[ "$(id_of 0) $(id_of 1)" == "$first $second" ]] || fail "other IDs"
    end_watch
    checked 0
    names_are appeared appeared ready
    [[ "$(id_of 0) $(id_of 1)" == "$first $second" ]] || fail "check has other IDs"
    events '[.[:2][] | .kind] == ["camera", "keychain"]' >/dev/null || fail "check names other kinds"
    dismiss_all
    sleep 2
    checked 1
    result="the same IDs from two runs of watch and one of check"
    ;;

two)
    launch watch --json
    expect 5 '.[0].event == "ready"' "ready"
    camera
    expect 30 'any(.[]; .kind == "camera")' "camera"
    start scripts/guest/promptlab.sh apple-events
    expect 30 'any(.[]; .kind == "automation") and ([.[] | select(.event == "appeared").id] | unique | length) == 2' "automation"
    dismiss_all
    expect 10 '[.[] | select(.event == "cleared").id] | unique | length == 2' "both cleared"

    # Stop its reader of the log, as if the log took long.
    forget
    before=$(number_of_events)
    camera
    log_child() { log_pid=$(pgrep -g "$pid" -x log); }
    wait_for 30 log_child || fail "it did not read the log"
    kill -STOP "$log_pid"
    start scripts/guest/promptlab.sh admin-password
    expect 20 ".[$before:] | [.[] | select(.event == \"appeared\").kind] == [\"privacy\", \"keychain-or-password\"]" "a prompt during a slow read"
    kill -0 "$log_pid" 2>/dev/null || fail "the read had ended"
    dismiss_all
    expect 5 ".[$before:] | map(select(.event == \"cleared\")) | length == 2" "both cleared during the slow read"
    kill -0 "$log_pid" 2>/dev/null || fail "the read had ended"
    end_watch
    ! kill -0 "$log_pid" 2>/dev/null || fail "its log command goes on"
    result="two at once, and two more while the log hung"
    ;;

lock)
    launch watch --json
    expect 5 '.[0].event == "ready" and .[0].complete == null' "ready"
    camera
    expect 30 'any(.[]; .kind == "camera")' "camera"
    before=$(number_of_events)
    display_off
    sleep 3
    [[ $(number_of_events) == "$before" ]] || fail "the lock changed something: $(tail -1 "$dir/events")"
    say "the lock changes nothing here"
    start scripts/guest/promptlab.sh admin-password
    expect 30 ".[$before:] | any(.kind == \"password\")" "a prompt behind the lock"
    before=$(number_of_events)
    display_on
    expect 5 ".[$before:] | [.[].event] == [\"appeared\", \"appeared\", \"ready\"] and .[2].complete == null" "all listed again after the unlock"
    events '([.[] | select(.event == "appeared").id] | unique | length) == 2' >/dev/null || fail "other IDs after the unlock"
    dismiss_all
    expect 5 'map(select(.event == "cleared")) | length == 2' "both cleared"
    end_watch
    display_off
    checked 2
    names_are ready
    events '.[0].complete == false and .[0].reason == "screen-locked"' >/dev/null || fail "check does not tell of the lock"
    display_on
    result="the same IDs before, during and after a lock"
    ;;

clock)
    set_clock() { sudo date -f %s $(($(date +%s) + $1)) >/dev/null || fail "could not set the clock"; }
    # Its next look comes only after the clock was set back.
    launch watch --json --interval 25
    expect 5 '.[0].event == "ready"' "ready"
    camera
    wait_for 20 is_up || fail "no prompt"
    sleep 1
    [[ $(number_of_events) == 1 ]] || fail "it saw the prompt too early for this test"
    set_clock -60
    say "the clock is a minute back"
    expect 60 'any(.[]; .kind == "camera" and .confidence == "certain" and .accessing.start != null)' "named by watch"
    end_watch
    checked 0
    events '.[0] | .kind == "camera" and .confidence == "certain"' >/dev/null || fail "not named by check: $(cat "$dir/events")"
    say "named by check"
    set_clock 60
    dismiss_all

    # Programs from before the change that ask after it. Going by the time of day, each
    # started after its request, and the shell after its own child.
    before_the_change() { # KIND_OF_ASKER SCRIPT...
        local asker=$1 go=$out/go-$1
        shift
        start open -n -W ~/verify-bin/LabHost.app --args "$@" "$go"
        wait_for 10 test -e "$go.ready" || fail "$asker did not start"
        sleep 1
        set_clock -60
        touch "$go"
        wait_for 20 is_up || fail "no prompt for $asker"
        checked 0
        # shellcheck disable=SC2016
        events '.[0] | .kind == "folder" and .confidence == "certain" and .responsible.name == "LabHost"
            and all(.accessing, .requesting, .responsible; .start != null)
            and (.accessing | has("parentsComplete") | not)
            and (.responsible.pid as $host | any(.accessing.parents[]; .pid == $host))' >/dev/null ||
            fail "$asker has no start or parents: $(cat "$dir/events")"
        say "$asker: $(events '.[0].accessing | "\(.name) with \(.parents | length) parents"')"
        set_clock 60
        dismiss_all
    }
    # shellcheck disable=SC2016
    before_the_change program /usr/bin/perl -e '
        open my $ready, ">", "$ARGV[0].ready"; close $ready;
        select undef, undef, undef, 0.1 until -e $ARGV[0];
        opendir my $folder, "$ENV{HOME}/Desktop"'
    # shellcheck disable=SC2016
    before_the_change shell /bin/bash -c '
        touch "$0.ready"; until [[ -e $0 ]]; do sleep 0.1; done; /bin/ls ~/Documents; exit $?'
    result="a prompt from before a clock change is named, and so is a program with its parents"
    ;;

sessions)
    # Programs that launchd starts outside of any session, as root and as another user.
    # Neither account may look into this home folder.
    shared=/private/tmp/promptwatch-sessions
    { mkdir -m 755 "$shared" && install -m 755 "$tool" "$shared/promptwatch"; } || fail "no shared folder"
    daemon() { # LABEL USER ARGUMENT... Its lines go to $shared/LABEL.jsonl
        local label=$1 user=$2 plist=/Library/LaunchDaemons/co.sstools.test-$1.plist argument
        shift 2
        install -m 666 /dev/null "$shared/$label.jsonl"
        {
            echo '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>'
            echo "<key>Label</key><string>co.sstools.test-$label</string><key>UserName</key><string>$user</string>"
            echo "<key>ProgramArguments</key><array><string>$shared/promptwatch</string>"
            for argument; do echo "<string>$argument</string>"; done
            echo "</array><key>RunAtLoad</key><true/><key>StandardOutPath</key><string>$shared/$label.jsonl</string></dict></plist>"
        } | sudo tee "$plist" >/dev/null
        daemons+=("$label")
        sudo launchctl bootstrap system "$plist" || fail "no daemon $label"
    }
    from() { jq -es "$2" "$shared/$1.jsonl" >/dev/null 2>&1; } # LABEL JQ
    exit_code() { sudo launchctl print "system/co.sstools.test-$1" | sed -n 's/.*last exit code = \([0-9]*\).*/\1/p'; }
    exited_with() { [[ $(exit_code "$1") == "$2" ]]; }
    checks() { # LABEL USER CODE JQ WHAT
        daemon "$1" "$2" check --json
        wait_for 40 exited_with "$1" "$3" || fail "$5: exit code $(exit_code "$1"), $(cat "$shared/$1.jsonl")"
        from "$1" "$4" || fail "$5: $(cat "$shared/$1.jsonl")"
        say "$5"
    }
    at_login='length == 1 and .[0].event == "ready" and .[0].complete == false and .[0].reason == "login-window"'

    launch watch --json
    expect 5 '.[0].event == "ready" and .[0].complete == null' "ready"
    daemon root-watch root watch --json
    camera
    expect 30 'any(.[]; .kind == "camera")' "camera"
    start scripts/guest/promptlab.sh admin-password
    expect 30 'any(.[]; .kind == "password")' "password"
    password='([.[] | select(.kind == "password")][0].id)'
    checks root-front root 0 'any(.[]; .kind == "camera") and any(.[]; .kind == "password") and last.event == "ready" and last.complete == null' "a daemon of root sees both"
    # This one may not read the log, so it names nothing.
    checks nobody-front nobody 0 'map(.event) == ["appeared", "appeared", "ready"] and last.complete == null' "a daemon of another user sees both"

    before=$(number_of_events)
    vm-screen switch
    expect 15 ".[$before:] | any(.event == \"blind\" and .reason == \"session-not-in-front\")" "the session went behind"
    expect 5 "$password as \$id | .[$before:] | map(select(.event | IN(\"blind\", \"appeared\", \"ready\")))
        | (last | .event == \"ready\" and .complete == false and .reason == \"session-not-in-front\")
        and any(.event == \"appeared\" and .id == \$id and .state == \"visible\")" "the password prompt is still there, and the list is incomplete"
    # shellcheck disable=SC2016  # $id is jq's
    expect 10 '([.[] | select(.kind == "camera")][0].id) as $id | any(.[]; .event == "cleared" and .id == $id)' "macOS ended the camera prompt"
    wait_for 10 from root-watch 'last | .event == "blind" and .reason == "cannot-list-windows"' ||
        fail "the daemon that was there before: $(tail -1 "$shared/root-watch.jsonl")"
    say "a daemon that looked at that session is blind"
    # SecurityAgent draws the login window, so this once looked like a password prompt.
    windows --json | jq -e 'any(.[]; .bundleID == "com.apple.SecurityAgent")' >/dev/null || fail "the password prompt has gone"
    checks root-login root 2 "$at_login" "a daemon of root that starts at the login window cannot tell"
    checks nobody-login nobody 2 "$at_login" "nor can one of another user"

    before=$(number_of_events)
    start scripts/guest/promptlab.sh keychain
    expect 30 ".[$before:] | any(.kind == \"keychain\")" "a new keychain prompt behind"
    # macOS refuses it, so nothing waits and nothing has to be told.
    forget
    asked=$SECONDS
    scripts/guest/promptlab.sh contacts >"$out/contacts.log" 2>&1
    grep -q '"answer":"denied"' "$out/contacts.log" || fail "contacts: $(cat "$out/contacts.log")"
    say "macOS refused a request for contacts behind, after $((SECONDS - asked)) s"
    end_prompts
    pkill -x PromptLab
    expect 15 '([.[] | select(.event == "appeared").id] | unique) - [.[] | select(.event == "cleared").id] == []' "all cleared"
    end_watch
    checked 2
    names_are ready
    events '.[0].complete == false and .[0].reason == "session-not-in-front"' >/dev/null || fail "check does not tell of the other session"
    result="behind the login window: own prompts seen, and never 'no prompts'"
    ;;

ends)
    launch watch --json --interval 3600
    expect 5 '.[0].event == "ready"' "ready"
    [[ $(ps -o ppid=,pgid=,tty= -p "$pid" | awk '{ print $2, $3 }') == "$pid ??" ]] || fail "not in a session of its own"
    pkill -USR1 -f "start-watch.pl $dir"
    ended_with 2 0
    say "ends when its output is closed, an hour before the next look"
    launch watch --json --interval 3600
    expect 5 '.[0].event == "ready"' "ready"
    end_watch
    say "ends on SIGTERM"
    # Only the process itself gets the signal, while it reads the log and runs a program.
    printf '#!/bin/sh\nexec sleep 100\n' >"$out/hang"
    chmod +x "$out/hang"
    launch watch --json --on-event "$out/hang"
    camera
    reads() { pgrep -g "$pid" -x log >/dev/null && pgrep -g "$pid" -x sleep >/dev/null; }
    wait_for 30 reads || fail "no log command and program"
    [[ $(pgrep -g "$pid" | wc -l) -ge 3 ]] || fail "its children left the group"
    kill -TERM "$pid"
    ended_with 2 143
    wait_for 2 group_is_empty || fail "left behind: $(ps -o pid,command -g "$pid")"
    dismiss_all
    result="ends when asked to, and leaves nothing behind"
    ;;

idle)
    minutes=${2:?minutes}
    launch watch --json
    expect 5 '.[0].event == "ready"' "ready"
    usage "minute 0"
    for ((minute = 1; minute <= minutes; minute++)); do
        sleep 60
        usage "minute $minute"
    done
    names_are ready
    say "a prompt each minute"
    for ((; minute <= 2 * minutes; minute++)); do
        camera
        wait_for 30 is_up || fail "no prompt"
        sleep 8
        # Three lines for each prompt, after `ready`.
        delays $((1 + 3 * (minute - minutes - 1)))
        dismiss_all
        sleep 1
        stop "$started"
        forget
        sleep 45
        usage "minute $minute"
    done
    events "map(select(.event == \"cleared\")) | length == $minutes" >/dev/null || fail "not every prompt was seen"
    end_watch
    result="$minutes minutes idle and $minutes prompts: $(grep 'minute' "$out/test.log" | tail -2 | head -1 | cut -d' ' -f2-)"
    ;;

many)
    number=${2:?number}
    launch watch --json
    expect 5 '.[0].event == "ready"' "ready"
    usage "prompt 0"
    for ((count = 1; count <= number; count++)); do
        camera
        # Named means that the log was read.
        wait_for 40 events "map(select(.event == \"updated\")) | length == $count" >/dev/null || fail "prompt $count was not named"
        dismiss_all
        wait_for 5 events "map(select(.event == \"cleared\")) | length == $count" >/dev/null || fail "prompt $count did not clear"
        stop "$started"
        forget
        ((count % 5)) || usage "prompt $count"
    done
    end_watch
    result="$number prompts: $(grep ' prompt ' "$out/test.log" | tail -1 | cut -d' ' -f2-)"
    ;;
*) exit 64 ;;
esac
raised_nothing
say "$result"
