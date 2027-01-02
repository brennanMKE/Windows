#!/bin/bash
# Belfry's helper for pictures of the screen (its issue 0282) against a real screen, for
# issue 0039. The joint/belfry-screen-* scenarios. belfry-screen comes with `--with`.
#
#   belfry-screen.sh states   a clear screen, a prompt, an unchanged screen, no permission,
#                             screen saver, display off, locked
#   belfry-screen.sh login    the login window in front
#   belfry-screen.sh cost     bytes, time, processor and memory
#
# Each run is a line of results.jsonl. What is not as agreed is counted, and the rest goes
# on, so that one run answers everything. It fails at the end if there was any.

# shellcheck source=scripts/guest/test-lib.sh
source "$(dirname "$0")/test-lib.sh"
part=${1-}
results=$out/results.jsonl
: >"$results"
wrong=0
trap 'launchctl remove co.sstools.test-screen 2>/dev/null; stop_all; end_prompts; tccutil reset All co.sstools.LabHost >/dev/null 2>&1' EXIT

unexpected() { say "NOT AS AGREED: $*"; wrong=$((wrong + 1)); }
expect() { # CASE JQ_CONDITION, of the last result
    tail -1 "$results" | jq -e "$2" >/dev/null || unexpected "$1: wanted $2"
}
# The helper has no time limit of its own.
helper() { # CASE ARGUMENT...
    local case=$1 pid code=0 hung=false
    shift
    : >"$out/answer"
    /usr/bin/time -l belfry-screen "$@" >"$out/answer" 2>"$out/time" &
    pid=$!
    if ! wait_for 20 eval "! kill -0 $pid 2>/dev/null"; then
        hung=true
        sample belfry-screen 2 -file "$out/hung-$(wc -l <"$results" | xargs).txt" >/dev/null 2>&1
        pkill -9 -x belfry-screen
    fi
    wait "$pid" || code=$?
    jq -nc --arg case "$case" --argjson code "$code" --argjson hung "$hung" --rawfile answer "$out/answer" --rawfile time "$out/time" '
        {case: $case, exit: $code, hung: $hung, answer: ($answer | try fromjson catch $answer),
         processor: ([$time | scan("([0-9.]+) (?:user|sys)")[0] | tonumber] | add),
         peakMB: ([$time | scan("([0-9]+)  peak memory footprint")[0] | tonumber / 1048576 | round] | first),
         errors: ($time | split("\n") | map(select(test(" real |^ +[0-9]+  ") | not)) | join(" ") | .[:300])}' |
        tee -a "$results"
}
capture() { # CASE FILE ARGUMENT...
    local case=$1 file=$2
    shift 2
    helper "$case" capture --write "$file" "$@"
}
is_picture() { # CASE FILE
    expect "$1" '.exit == 0 and .answer.state == "ok" and .hung == false'
    if [[ -s $2 ]]; then
        say "$1: $(sips -g pixelWidth -g pixelHeight -g format "$2" | tail -3 | xargs), $(stat -f %z "$2") bytes"
    else
        unexpected "$1: no file"
    fi
}
is_refused() { # CASE STATE FILE
    expect "$1" ".exit == 3 and .answer.state == \"$2\" and .hung == false"
    [[ ! -e $3 ]] || unexpected "$1: a file appeared"
}
state() { # CASE STATE NAME: one that gives no picture
    helper "$1: status" status
    capture "$1" "$out/$3.heic" --box 1600x1000
    is_refused "$1" "$2" "$out/$3.heic"
}
open_now() { PromptProbe 2>/dev/null; }
none_is_open() { open_now | jq -e '.prompts == []' >/dev/null; }
one_is_open() { open_now | jq -e '.prompts | length == 1' >/dev/null; }
warning_is_up() { windows --json | jq -e 'any(.[]; .bundleID == "com.apple.accessibility.universalAccessAuthWarn")' >/dev/null; }
clear_up() {
    end_prompts
    wait_for 15 none_is_open || fail "a prompt stays"
}
# Started by launchd, so nothing that has the permission is responsible for it.
by_launchd() { # NAME COMMAND...
    local name=$1
    shift
    # shellcheck disable=SC2016  # the inner shell's
    launchctl submit -l co.sstools.test-screen -- /bin/bash -c \
        'out=$0; [[ -e $out.exit ]] && sleep 600; "$@" >"$out.json" 2>"$out.err"; echo $? >"$out.exit"; sleep 600' "$out/$name" "$@"
    wait_for 30 test -s "$out/$name.exit" || { unexpected "$name hangs"; sample belfry-screen 2 -file "$out/$name-hung.txt" >/dev/null 2>&1; }
    sleep 4 # a dialog can come later
    jq -nc --arg case "launchd: $name" --arg code "$(cat "$out/$name.exit" 2>/dev/null)" --rawfile answer "$out/$name.json" \
        --argjson dialog "$(warning_is_up && echo true || echo false)" \
        '{case: $case, exit: ($code | tonumber? // null), answer: ($answer | try fromjson catch $answer), dialog: $dialog}' | tee -a "$results"
    launchctl remove co.sstools.test-screen
    pkill -9 -x belfry-screen
    sleep 1
}
finish() {
    ((wrong == 0)) || fail "$wrong not as agreed, $part"
    say "$(wc -l <"$results" | xargs) results, all as agreed, $part"
}

command -v belfry-screen >/dev/null || fail "no belfry-screen: use --with"
shasum -a 256 "$(command -v belfry-screen)"
case $part in
states)
    helper "clear: status" status
    capture "clear" "$out/clear.heic" --box 1600x1000
    is_picture "clear" "$out/clear.heic"
    capture "a file that exists" "$out/clear.heic" --box 1600x1000
    expect "a file that exists" '.exit != 0'

    # The clock of the menu bar can change in between, so try more than once.
    for try in 1 2 3; do
        capture "unchanged, first, try $try" "$out/first-$try.heic" --box 1600x1000
        hash=$(tail -1 "$results" | jq -r '.answer.hash // ""')
        capture "unchanged, second, try $try" "$out/second-$try.heic" --box 1600x1000 --if-not "$hash"
        tail -1 "$results" | jq -e '.answer.state == "unchanged"' >/dev/null && break
    done
    expect "unchanged" '.exit == 0 and .answer.state == "unchanged"'
    [[ ! -e $out/second-$try.heic ]] || unexpected "unchanged: a file appeared"

    start scripts/guest/promptlab.sh camera
    wait_for 40 one_is_open || fail "no prompt"
    sleep 1
    for format in heic jpeg; do
        capture "with a prompt, $format" "$out/prompt.$format" --box 1600x1000 --format "$format"
        is_picture "with a prompt, $format" "$out/prompt.$format"
        screen-picture read "$out/prompt.$format" | jq -c '[.lines[]?] | join(" | ") | .[:400]' | tee "$out/prompt-$format.txt"
        grep -qi "camera" "$out/prompt-$format.txt" || unexpected "the prompt cannot be read in the $format"
    done
    capture "another screen than the hash" "$out/other.heic" --box 1600x1000 --if-not "$hash"
    is_picture "another screen than the hash" "$out/other.heic"
    stop "$started"
    clear_up

    mark=$(uuidgen)
    logger "$mark"
    by_launchd status "$(command -v belfry-screen)" status
    by_launchd capture "$(command -v belfry-screen)" capture --write "$out/launchd.heic" --box 1600x1000
    expect "launchd" '.exit == 3 and .answer.state == "noPermission"'
    [[ ! -e $out/launchd.heic ]] || unexpected "launchd: a file appeared"
    jq -se 'map(select(.case | startswith("launchd"))) | length == 2 and all(.[]; .dialog == false)' "$results" >/dev/null ||
        unexpected "launchd: macOS showed a dialog"
    log show --last 5m --info --style compact --predicate \
        "(process == 'tccd' AND eventMessage CONTAINS 'kTCCServiceScreenCapture') OR
         (process == 'tccd' AND eventMessage CONTAINS 'universalaccessAuthWarn') OR
         (process == 'logger' AND eventMessage CONTAINS '$mark')" | sed "1,/$mark/d" >"$out/launchd-tccd.log"
    say "requests to tccd for a prompt: $(grep -c 'preflight=no' "$out/launchd-tccd.log"), dialogs asked for: $(grep -c universalaccessAuthWarn "$out/launchd-tccd.log")"
    # The control: a program that just takes a picture does raise the dialog, seen in the same way.
    by_launchd control "$(command -v screen-picture)" display 1600 1000 "$out/control.png"
    expect "the control raises a dialog, or the check above says nothing" '.dialog == true'
    clear_up

    open -a ScreenSaverEngine
    saver_runs() { pgrep -x ScreenSaverEngine >/dev/null || windows --json | jq -e 'any(.[]; .bundleID | test("ScreenSaver"; "i"))' >/dev/null; }
    wait_for 10 saver_runs || fail "no screen saver"
    sleep 5
    is_locked && locked=yes || locked=no
    helper "screen saver, locked: $locked: status" status
    capture "screen saver, locked: $locked" "$out/saver.heic" --box 1600x1000
    say "screen saver: a file: $([[ -e $out/saver.heic ]] && echo yes || echo no)"
    pkill -x ScreenSaverEngine
    display_off
    display_on

    display_off
    sleep 2
    state "display off" asleep off
    has_shield || unexpected "the helper turned the display on"
    display_on

    lock_screen
    sleep 1
    caffeinate -u -t 2
    has_shield && fail "the display is off behind the lock"
    state "locked, display on" locked locked
    has_shield && say "the display went off meanwhile"
    is_locked || fail "the lock is gone"
    ;;
login)
    capture "before" "$out/before.heic" --box 1600x1000
    is_picture "before" "$out/before.heic"
    vm-screen switch
    sleep 5
    state "login window in front" locked login
    ;;
cost)
    helper "status" status
    capture "first" "$out/warm.heic" --box 1600x1000
    start screen-picture sample "$out/words.json" 0.6
    wait_for 20 test -s "$out/words.json" || fail "no sample"
    sleep 2
    for box in 1600x1000 3200x2000; do
        for format in heic jpeg; do
            for run in 1 2 3; do
                capture "$box $format, run $run" "$out/$box-$run.$format" --box "$box" --format "$format"
                is_picture "$box $format, run $run" "$out/$box-$run.$format"
            done
        done
    done
    ;;
*) exit 64 ;;
esac
finish
