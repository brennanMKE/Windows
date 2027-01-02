#!/bin/bash
# The guest's half of scripts/verify.sh. Never run it directly on a Mac.
#
#   scenario.sh prepare first|again   after the clone's first boot, and after
#                                     each later one
#   scenario.sh run DIR DETECTOR      DIR/scenario.json is the scenario, and
#                                     everything it leaves goes to DIR
#
# `run` writes DIR/result.json: {"verdict": "PASS" or "FAIL", "expected",
# "actual", "seconds", "clean"}. "clean" is false if something is still on the
# screen, and then the clone must not be used again. Without a usable starting
# point it exits 3 and writes no result. A test finds DIR in TEST_OUT.

set -uo pipefail
if [[ $(/usr/sbin/sysctl -n kern.hv_vmm_present) != 1 ]]; then
    echo "This raises and answers permission prompts, so it runs only in a VM." >&2
    exit 2
fi
cd "$(dirname "$0")/../.." || exit 2
PATH=$HOME/verify-bin:$PATH
baseline=~/baseline.json

# The image opens Safari at login. Its title can hold a page address, which
# must not end up in saved results.
window_list() { windows --json | jq 'map(select(.bundleID != "com.apple.Safari"))'; }

# Windows that were not there after `prepare`, without the menu bar and widgets,
# which come and go by themselves.
new_windows() {
    windows --json | jq -r --slurpfile old "$baseline" '
        ["com.apple.controlcenter", "com.apple.notificationcenterui", "com.apple.dock", "<none>"] as $chrome
        | .[] | select(.windowID as $id | any($old[0][]; .windowID == $id) | not)
        | select(.bundleID as $b | any($chrome[]; . == $b) | not)
        | "\(.bundleID) window, layer \(.layer)"'
}

# Seconds since the guest started. Not the time of day, which can jump after a
# restart. Each call is a process of its own, so the clock must also count from
# the same point for all of them, as this one does.
now() { perl -MTime::HiRes=clock_gettime,CLOCK_MONOTONIC_RAW -e 'printf "%.3f", clock_gettime(CLOCK_MONOTONIC_RAW)'; }

# wait_for SECONDS COMMAND... until it succeeds.
wait_for() {
    local tries=$(($1 * 5))
    shift
    until "$@"; do
        ((tries-- > 0)) || return 1
        sleep 0.2
    done
}
no_new_windows() { local new; new=$(new_windows) && [[ -z $new ]]; }
reminder_is_up() { [[ $(prompt-ui read) == *"private window picker"* ]]; }
no_reminder() { ! reminder_is_up; }
no_safari() { ! pgrep -xq Safari; }
ended() { ! kill -0 "$1" 2>/dev/null; }

# Save what macOS logged about prompts since the log line MARK, and list the
# causes, as one "CAUSE CLIENT" line each. A mark, because the guest's clock can
# jump back many seconds soon after a restart, and a start time then finds the
# lines of earlier scenarios too, or misses its own.
causes_logged() { # MARK FILE
    log show --last boot --info --debug --style compact --predicate \
        "(process == 'tccd' AND (eventMessage CONTAINS 'AUTHREQ' OR
            eventMessage CONTAINS 'Prompting for access to indirect object')) OR
         (process == 'securityd' AND eventMessage BEGINSWITH 'displaying keychain prompt') OR
         (process == 'authd' AND (eventMessage CONTAINS ' evaluates ' OR
            eventMessage CONTAINS 'running mechanism builtin:authenticate')) OR
         (process == 'syspolicyd' AND (eventMessage BEGINSWITH 'present prompt' OR
            eventMessage BEGINSWITH 'Prompt shown')) OR
         (process == 'nehelper' AND eventMessage CONTAINS 'prompting for') OR
         (process == 'logger' AND eventMessage CONTAINS '$1')" 2>&1 |
        sed "1,/$1/d" >"$2"
    # shellcheck disable=SC2016
    perl -ne '
        sub name { my $name = shift; $name =~ s{.*/}{}; $name }
        if (/AUTHREQ_PROMPTING: .*service=(\w+), subject=Sub:\{([^}]*)\}/) {
            print "$1 $2\n";
        # Automation has a line of its own, with the name of the app, not its ID.
        } elsif (/Prompting for access to indirect object .* by (.*)/) {
            print "kTCCServiceAppleEvents $1\n";
        } elsif (/displaying keychain prompt for (.*?)\(\d+\)/) {
            print "keychain ", name($1), "\n";
        } elsif (/Local network preference not yet set, prompting for .* \((.*)\)/) {
            print "local-network $1\n";
        # Gatekeeper logs the type and then the app, in two lines of one thread. At
        # the first start of an app it knows both IDs, but later perhaps neither.
        } elsif (/syspolicyd\[(\d+:\w+)\].* present prompt: .*type=(\w+)/) {
            $type{$1} = $2;
        } elsif (/syspolicyd\[(\d+:\w+)\].* Prompt shown .*\(id: (.*?)\), \(bundle_id: (.*?)\)/) {
            print "gatekeeper-", $type{$1} // "unknown", " ",
                (grep({ $_ ne "(null)" } $3, $2), "unknown")[0], "\n";
        # The rights follow on lines of their own. Most requests need no prompt,
        # so one counts only when the step that asks for a password starts.
        } elsif (/ Process (.*) \(PID \d+\) evaluates .*\(engine (\d+),/) {
            ($client, $engine) = (name($1), $2);
            $requests{$engine} = [];
        } elsif (defined $engine && /^\s+"?([\w.-]+)"?,?$/) {
            push @{$requests{$engine}}, "$1 $client\n";
        } elsif (/engine (\d+): running mechanism builtin:authenticate \(/) {
            print @{$requests{$1} // []};
        }' "$2" | sort -u
}

prepare() {
    pkill -x Safari
    wait_for 10 no_safari || { echo "Safari did not close" >&2; exit 3; }

    # The first screenshot in a clone raises a reminder that the guest agent can
    # record the screen, in the same kind of window as a privacy prompt. It can
    # take many seconds to appear, so without it nothing can be trusted: it
    # could come up later and pass for the prompt that a scenario expects. The
    # answer outlasts a restart.
    if [[ $1 == first ]]; then
        screencapture -x /tmp/prime.png
        if ! wait_for 45 reminder_is_up || ! prompt-ui allow-screenshots ||
            ! wait_for 5 no_reminder; then
            echo "Could not get the screenshot reminder out of the way" >&2
            exit 3
        fi
    fi
    window_list >"$baseline"
}

# A scenario that is a command of its own. A screen that it leaves locked is not clear,
# so the clone is not used again.
run_test() {
    local dir=$1 scenario=$1/scenario.json limit code=0 verdict=PASS start_time job clean=true service
    limit=$(jq -r .within "$scenario") service=$(jq -r '.reset // ""' "$scenario")
    if ! no_new_windows; then
        echo "The screen was not clear before the scenario: $(new_windows)" >&2
        exit 3
    fi
    start_time=$(now)
    set -m
    TEST_OUT=$dir /bin/bash -c "$(jq -r .test "$scenario")" >"$dir/test.log" 2>&1 </dev/null &
    job=$!
    set +m
    if wait_for "$limit" ended "$job"; then
        wait "$job" || code=$?
    else
        code=124
        echo "still running after $limit s" >>"$dir/test.log"
    fi
    kill -- "-$job" 2>/dev/null
    ((code)) && verdict=FAIL
    wait_for 5 no_new_windows || clean=false
    if [[ -n $service ]]; then
        # shellcheck disable=SC2086  # a service, or a service and a bundle ID
        tccutil reset $service >"$dir/reset.log" 2>&1 || clean=false
    fi
    jq -n --arg verdict "$verdict" --argjson code "$code" --argjson clean "$clean" \
        --arg last "$(tail -1 "$dir/test.log")" \
        --arg seconds "$(perl -e 'printf "%.0f", $ARGV[0] - $ARGV[1]' "$(now)" "$start_time")" '{
            verdict: $verdict, seconds: $seconds, clean: $clean, expected: "exit code 0",
            actual: "\($code) after \($seconds) s: \($last)", on_screen: ""
        }' >"$dir/result.json"
}

run() {
    local dir=$1 detector=$2 scenario=$1/scenario.json
    local trigger limit service cause words mark start_time job state code logged verdict='' reason='' seconds='' clean=true
    field() { jq -r --arg key "$1" '.[$key] // ""' "$scenario"; }
    trigger=$(field trigger) limit=$(field within) service=$(field reset) cause=$(field cause) words=$(field text)

    if ! no_new_windows; then
        echo "The screen was not clear before the scenario: $(new_windows)" >&2
        exit 3
    fi
    window_list >"$dir/windows-before.json"

    mark="scenario-$(uuidgen)"
    logger "$mark"
    # Its own process group, so that all of it can be ended.
    set -m
    /bin/bash -c "$trigger" >"$dir/trigger.log" 2>&1 </dev/null &
    job=$!
    set +m

    # Ask the detector until it says what is expected or time runs out. If no
    # prompt is expected, any report of one ends the wait.
    start_time=$(now)
    while :; do
        if ! /bin/bash -c "$detector" >"$dir/detector.json" 2>"$dir/detector.log" </dev/null ||
            ! jq -e '.prompts | type == "array"' "$dir/detector.json" >/dev/null 2>&1; then
            verdict=FAIL reason="nothing: the detector failed"
            break
        fi
        seconds=$(perl -e 'printf "%.1f", $ARGV[0] - $ARGV[1]' "$(now)" "$start_time")
        verdict=$(jq -r --slurpfile want "$scenario" '
            def fits($want): . as $prompt
                # Here the asking program does not wait, and is often gone already.
                | ($want.kind | IN("accessibility", "screen-recording", "input-monitoring")) as $ended
                | .kind == $want.kind and .confidence == ($want.confidence // "certain")
                and (.program // "none") == $want.program
                and all("accessing", "requesting", "responsible";
                    . as $role | $prompt[$role] as $process
                    | $want[$role] == null or ($process.name // "none") == $want[$role]
                        and ($process == null or $process.start != null or $ended))
                # An app that started the command is among its parents.
                and ($want.accessing == null or .responsible.pid == null
                    or .responsible.pid == .accessing.pid or $ended
                    or any(.accessing.parents[]?; .pid == $prompt.responsible.pid));
            $want[0] as $want
            | if $want.kind == "none" then (if .prompts == [] then "none so far" else "FAIL" end)
              elif (.prompts | length) == 1 and (.prompts[0] | fits($want)) then "PASS"
              else "" end' "$dir/detector.json")
        [[ $verdict == FAIL ]] && break
        if perl -e 'exit !($ARGV[0] > $ARGV[1])' "$seconds" "$limit"; then
            # Too late, even if this last answer was the right one.
            if [[ $verdict == "none so far" ]]; then verdict=PASS; else verdict=FAIL; fi
            break
        fi
        [[ $verdict == PASS ]] && break
        sleep 0.2
    done

    if reminder_is_up; then
        echo "The screenshot reminder came up during the scenario" >&2
        exit 3
    fi
    if kill -0 "$job" 2>/dev/null; then
        state="the trigger was still waiting"
    else
        wait "$job"
        code=$?
        state="the trigger ended with code $code"
        # Otherwise a misspelled trigger would pass where no prompt is expected.
        ((code == 126 || code == 127)) && verdict=FAIL reason="nothing: the trigger could not run"
    fi

    # The window list and the text come before the screenshot, so that nothing
    # the screenshot causes can get into them.
    [[ $(field kind) == none ]] || sleep 0.5 # let it finish appearing
    window_list >"$dir/windows-after.json"
    prompt-ui read >"$dir/prompt.json" 2>"$dir/prompt-ui.log"
    screencapture -x "$dir/screen.png" 2>"$dir/screencapture.log"
    # The prompt itself and macOS's log have to confirm what the detector says.
    logged=$(causes_logged "$mark" "$dir/causes.log")
    if [[ $verdict == PASS ]]; then
        if [[ -n $words ]] && ! jq -e --arg words "$words" \
            'length == 1 and any(.[0].texts[]; contains($words))' "$dir/prompt.json" >/dev/null; then
            verdict=FAIL reason="a prompt, but without the text $words"
        elif [[ -n $cause && $logged != "$cause" ]]; then
            verdict=FAIL reason="a prompt, but the log says ${logged:-no cause} instead of $cause"
        fi
    fi

    # Put things back: refuse the prompt, let the trigger see that and end it if
    # it does not, and forget the refusal.
    prompt-ui dismiss 2>>"$dir/prompt-ui.log"
    wait_for 5 ended "$job"
    kill -- "-$job" 2>/dev/null
    wait "$job" 2>/dev/null
    wait_for 5 no_new_windows || clean=false
    if [[ -n $service ]]; then
        # shellcheck disable=SC2086  # a service, or a service and a bundle ID
        tccutil reset $service >"$dir/reset.log" 2>&1 || clean=false
    fi

    jq -n --arg verdict "$verdict" --arg reason "$reason" --arg seconds "$seconds" --arg state "$state" \
        --argjson clean "$clean" --slurpfile want "$scenario" --slurpfile screen "$dir/prompt.json" \
        --slurpfile got <(jq . "$dir/detector.json" 2>/dev/null) '
        def name: "\(.kind) by \(.program // "none")"
            + if (.confidence // "certain") != "certain" then ", \(.confidence)" else "" end
            + ([("accessing", "requesting", "responsible") as $role
                | .[$role] | (.name? // .) | strings | "\($role) \(.)"] | map(", " + .) | add // "");
        $want[0] as $want
        | {
            verdict: $verdict, seconds: $seconds, clean: $clean,
            expected: (if $want.kind == "none" then "no prompt"
                       else ($want | name) end + " within \($want.within) s"),
            actual: (if $reason != "" then $reason
                     elif $got[0].prompts == [] then "no prompt in \($seconds) s, and \($state)"
                     else ([$got[0].prompts[] | name] | join(" and ")) + " after \($seconds) s"
                     end
                    ),
            on_screen: ([$screen[0][]?.texts[0]] | join(" and "))
        }' >"$dir/result.json"
}

case ${1-} in
prepare) prepare "$2" ;;
run)
    if jq -e .test "$2/scenario.json" >/dev/null; then run_test "$2"; else run "$2" "$3"; fi
    ;;
*) echo "Usage: scenario.sh prepare first|again | run DIR DETECTOR" >&2; exit 64 ;;
esac
