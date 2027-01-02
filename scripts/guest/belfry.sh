#!/bin/bash
# What a client of Belfry is told about real prompts that promptwatch finds. The scenarios
# joint/belfry*, which need `belfry` and `belfry-host`: scripts/verify.sh --with FOLDER.
#
#   belfry.sh        every kind that it words in its own way, and another session in front
#   belfry.sh lock   prompts raised before a lock and behind it, with the display off
#
# A throwaway server of Belfry runs in the user's session, started through LabHost. It
# starts promptwatch by itself. A second promptwatch writes its lines beside it, in
# $out/watch/events, to compare them if a snapshot is wrong.

# shellcheck source=scripts/guest/test-lib.sh
source "$(dirname "$0")/test-lib.sh"
belfry=$HOME/verify-bin/belfry
snapshots=$out/snapshots.jsonl
export BELFRY_CLIENT_HOME=$out/client
mkdir -p "$BELFRY_CLIENT_HOME" "$out/watch" && : >"$snapshots"
mark="belfry-$(uuidgen)"

forget() {
    local id
    for id in PromptLab LabHost; do tccutil reset All "co.sstools.$id"; done >/dev/null 2>&1
    # The terminal's prompt can be charged to a program without a bundle ID.
    tccutil reset SystemPolicyDesktopFolder >/dev/null 2>&1
}
trap 'pkill -x belfry; pkill -x belfry-host; pkill -x promptwatch; stop_all; forget' EXIT
forget

[[ -x $belfry && -x $belfry-host ]] || fail "belfry and belfry-host are not there: use --with"
{ sudo mkdir -p /usr/local/bin && sudo install -m 755 ~/verify-bin/promptwatch /usr/local/bin/promptwatch; } ||
    fail "could not install promptwatch"
logger "$mark"

# --- The server and its client ---

# shellcheck disable=SC2016  # the inner shell's
start open -n -W ~/verify-bin/LabHost.app --args /bin/bash -c \
    'tail -f /dev/null | "$0" test-server --json --exit-with-stdin >"$1/server.json" 2>"$1/server.err"' "$belfry" "$out"
wait_for 30 test -s "$out/server.json" || fail "no server: $(cat "$out/server.err")"
server() { jq -r ".$1" "$out/server.json"; }
socket=$(server socket)
"$belfry" hosts pair "127.0.0.1:$(server port)" --name joint --pin "$(server pairingCode)" --key-pin "$(server pin)" \
    >"$out/pair.log" 2>&1 || fail "not paired: $(cat "$out/pair.log")"
say "paired"

# It wants a person in a terminal. This is a server for this test only, in a VM.
cat >"$out/terminal.exp" <<'EXPECT'
set timeout 120
spawn -noecho {*}$argv
expect eof
exit [lindex [wait] 3]
EXPECT
in_terminal() { /usr/bin/expect -f "$out/terminal.exp" -- "$@"; }
in_terminal "$belfry" prompts on --socket "$socket" >"$out/on.log" 2>&1 || fail "not turned on: $(cat "$out/on.log")"
"$belfry" prompts --json --socket "$socket" | tee "$out/prompts.json" | jq -e .enabled >/dev/null ||
    fail "still off: $(cat "$out/prompts.json")"

set -m
"$belfry" data prompts --socket "$socket" >"$snapshots" 2>"$out/data.err" </dev/null &
jobs+=("$!")
set +m
start open -n -W ~/verify-bin/LabHost.app --args "$PWD/scripts/guest/start-watch.pl" "$out/watch" ~/verify-bin/promptwatch watch --json

# --- What it says ---

last() { tail -1 "$snapshots" | jq -ec ".data | $1"; }
expect() { # SECONDS JQ_CONDITION WHAT, of the newest snapshot
    wait_for "$1" last "$2" >/dev/null 2>&1 ||
        fail "not seen: $3. Snapshot: $(tail -1 "$snapshots" | cut -c1-600) $(cat "$out/data.err") promptwatch: $(tail -2 "$out/watch/events" | cut -c1-900)"
    say "$3: $(last '[.prompts[] | del(.id, .firstSeenAt)]')"
}
none_is_up() {
    ! windows --json | jq -e 'any(.[]; .bundleID | IN("com.apple.UserNotificationCenter", "com.apple.SecurityAgent",
        "com.apple.accessibility.universalAccessAuthWarn"))' >/dev/null
}
dismiss() {
    local tries=10
    until none_is_up; do
        ((tries-- > 0)) || fail "the prompts did not go away"
        prompt-ui dismiss
        sleep 0.7
    done
    expect 10 '.prompts == [] and .watcher == "running" and .complete != false' "gone"
}

expect 10 '.watcher == "running" and .prompts == [] and .complete != false' "it looks, and nothing is open"

# --- Behind a lock that only a password ends ---

clock() { perl -MTime::HiRes=time -e 'printf "%.2f", time'; }
after() { perl -e 'printf "%.1f", $ARGV[1] - $ARGV[0]' "$1" "$2"; }
window_of() { windows --json | jq -e --arg id "$1" 'any(.[]; .bundleID == $id)' >/dev/null; }
told_since() { # TIME JQ_CONDITION: when the first such snapshot came to the client
    jq -nr --argjson since "$1" "first(inputs | select(.at >= \$since and (.data | $2)) | .at) // \"never\"" "$out/arrivals.jsonl"
}
state_is() { # WHEN: recorded, not judged
    last '{complete, reason, watcher, prompts: (.prompts | length)}' | jq -c --arg when "$1" '{when: $when} + .' | tee -a "$out/states.jsonl"
}
raise() { # WHAT OWNER JQ_CONDITION COMMAND...
    local what=$1 owner=$2 condition=$3 since shown
    shift 3
    since=$(clock)
    start "$@"
    wait_for 30 window_of "$owner" || fail "no window: $what"
    shown=$(clock)
    expect 30 "$condition" "$what"
    sleep 0.5 # for its line in arrivals.jsonl
    say "$what, in seconds after the request was started: window seen $(after "$since" "$shown"), first told $(after "$since" \
        "$(told_since "$since" "any(.prompts[]; .firstSeenAt != null and (.kind != \"camera\" or \"$what\" == \"camera\"))")"), named $(after "$since" "$(told_since "$since" "$condition")")"
}
lock_part() {
    local center=com.apple.UserNotificationCenter warning=com.apple.accessibility.universalAccessAuthWarn
    local camera='any(.prompts[]; .kind == "camera" and .confidence == "certain" and .permission == "kTCCServiceCamera" and .appName == "PromptLab")'
    local id since old
    # shellcheck disable=SC2016  # Perl's
    start /bin/bash -c 'tail -n +1 -F "$0" | perl -MTime::HiRes=time -ne "BEGIN { \$| = 1 } s/^\{/sprintf(q({\"at\":%.2f,), time)/e; print" >"$1"' \
        "$snapshots" "$out/arrivals.jsonl"
    wait_for 10 test -s "$out/arrivals.jsonl" || fail "no arrivals"

    raise "camera" "$center" "(.prompts | length) == 1 and $camera" scripts/guest/promptlab.sh camera
    id=$(last '.prompts[0].id')
    state_is "a camera prompt, not locked"
    since=$(clock)
    lock_screen
    sleep 15 # longer than the 10 seconds in which promptwatch distrusts the list
    expect 1 "(.prompts | length) == 1 and .prompts[0].id == $id and $camera" "1. the same camera prompt, locked"
    [[ $(told_since "$since" '.prompts == []') == never ]] || fail "it left the list for a moment"
    state_is "locked, display on or off by itself"
    display_off
    sleep 12
    expect 1 "(.prompts | length) == 1 and .prompts[0].id == $id and $camera" "1. the same camera prompt, display off"
    state_is "locked, display off"

    raise "2. accessibility behind the lock" "$warning" "(.prompts | length) == 2 and $camera and any(.prompts[]; .kind == \"accessibility\"
        and .confidence == \"certain\" and .permission == \"kTCCServiceAccessibility\" and .appName == \"PromptLab\" and .origin == \"otherApp\")" \
        scripts/guest/promptlab.sh accessibility stay
    state_is "locked, a second prompt"
    since=$(clock)
    pkill -9 -x universalAccessAuthWarn
    expect 20 "(.prompts | length) == 1 and .prompts[0].id == $id" "3. accessibility has left, the camera stays"
    sleep 0.5
    say "3. told $(after "$since" "$(told_since "$since" '.prompts | length == 1')") s after its end"
    since=$(clock)
    pkill -9 -x UserNotificationCenter
    expect 20 '.prompts == []' "3. the camera has left too"
    sleep 0.5
    say "3. told $(after "$since" "$(told_since "$since" '.prompts == []')") s after its end"
    state_is "locked, nothing open"

    raise "2. folder in a terminal behind the lock" "$center" '(.prompts | length) == 1 and (.prompts[0] | .kind == "folder"
        and .confidence == "certain" and .permission == "kTCCServiceSystemPolicyDesktopFolder" and .programName == "ls"
        and .source == "terminal" and .origin == "thisServer" and (.terminalID | type == "string"))' \
        /usr/bin/expect -f "$out/terminal.exp" -- "$belfry" attach --new --host joint -- /bin/ls "$HOME/Desktop"
    id=$(last '.prompts[0].id')

    # Belfry's own promptwatch starts again behind the lock. The one beside it goes on.
    old=$(pgrep -x promptwatch | grep -vx "$(cat "$out/watch/pid")")
    [[ $old =~ ^[0-9]+$ ]] || fail "which promptwatch is Belfry's? $old"
    kill -9 "$old"
    # shellcheck disable=SC2329  # wait_for calls it
    replaced() { pgrep -x promptwatch | grep -vx "$(cat "$out/watch/pid")" | grep -qvx "$old"; }
    wait_for 60 replaced || fail "Belfry did not start promptwatch again"
    expect 30 '.watcher == "running" and .complete == false and (.prompts | length) == 1 and .prompts[0].kind == "folder"' "4. promptwatch started behind the lock"
    state_is "locked, promptwatch started again"
    has_shield || fail "the display came on"
    is_locked || fail "the lock is gone"
    end_prompts
    expect 20 '.prompts == []' "3. the folder has left"
    state_is "locked, started again, nothing open"
    say "all seen behind the lock; see states.jsonl for how the list was marked"
}
if [[ ${1-} == lock ]]; then
    lock_part
    exit
fi

# --- Every kind ---

start scripts/guest/promptlab.sh camera
expect 30 '.prompts | length == 1 and (.[0] | .kind == "camera" and .confidence == "certain"
    and .permission == "kTCCServiceCamera" and .origin == "otherApp" and .appName == "PromptLab")' "camera of another app"
dismiss

set -m
in_terminal "$belfry" attach --new --host joint -- /bin/ls "$HOME/Desktop" >"$out/attach.log" 2>&1 </dev/null &
jobs+=("$!")
set +m
expect 40 '.prompts | length == 1 and (.[0] | .kind == "folder" and .confidence == "certain" and .programName == "ls"
    and .origin == "thisServer" and .source == "terminal" and (.terminalID | type == "string"))' "a folder, from a terminal of the server"
"$belfry" data terminals --socket "$socket" --once >"$out/terminals.json" 2>&1
grep -q "$(last '.prompts[0].terminalID' | tr -d '"')" "$out/terminals.json" || fail "no terminal with that ID: $(cut -c1-500 "$out/terminals.json")"
say "the terminal is in the server's list"
dismiss

# These requests return at once. An app that runs on is found, and one that has ended is not.
start scripts/guest/promptlab.sh screen-recording stay
expect 30 '.prompts | length == 1 and (.[0] | .kind == "screen-recording" and .confidence == "certain"
    and .permission == "kTCCServiceScreenCapture" and .origin == "otherApp" and .appName == "PromptLab")' "screen recording"
dismiss
start scripts/guest/promptlab.sh input-monitoring
expect 30 '.prompts | length == 1 and (.[0] | .kind == "input-monitoring" and .confidence == "certain"
    and .permission == "kTCCServiceListenEvent" and .origin == "unknown" and .programName == "PromptLab")' "input monitoring, by a program that has ended"
dismiss

start scripts/guest/promptlab.sh keychain
expect 30 '.prompts | length == 1 and (.[0] | .kind == "keychain" and .confidence == "certain" and .origin == "unknown")' "keychain, whose app macOS does not tell"
# Two at once.
start scripts/guest/promptlab.sh local-network
expect 60 '.prompts | length == 2 and .[0].kind == "keychain" and (.[1] | .kind == "local-network"
    and .origin == "unknown" and .appName == "PromptLab")' "local network as well, with only a name"
dismiss

# The server's own programs asked for nothing. In the terminal it was `ls`.
log show --last boot --info --style compact --predicate \
    "(process == 'tccd' AND eventMessage BEGINSWITH 'AUTHREQ_ATTRIBUTION') OR
     (process == 'tccd' AND eventMessage BEGINSWITH 'AUTHREQ_PROMPTING') OR
     (process == 'logger' AND eventMessage CONTAINS '$mark')" | sed "1,/$mark/d" >"$out/requests.log"
prompting=$(grep -c AUTHREQ_PROMPTING "$out/requests.log")
[[ $prompting == 2 ]] || fail "$prompting privacy prompts instead of the camera and the folder"

vm-screen switch
expect 20 '.complete == false or .watcher != "running"' "another session in front"
last '.reason == "session-not-in-front"' >/dev/null || fail "the reason is missing: $(tail -1 "$snapshots")"
jq -r .event "$out/watch/events" | sort | uniq -c
result="camera, folder in a terminal, screen recording, input monitoring, keychain, local network and another session: all as agreed"
say "$result"
