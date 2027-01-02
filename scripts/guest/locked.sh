#!/bin/bash
# What PromptKit says about prompts when the screen locks. The locked-* scenarios.
#
#   locked.sh raised-before   five prompts, the lock, the display goes off, they end
#   locked.sh raised-while    every kind behind the lock, with the display on and off
#   locked.sh unlock          a prompt before, during and after a lock
#
# PromptProbe watches all the time, so that its rules for a lock count too.

# shellcheck source=scripts/guest/test-lib.sh
source "$(dirname "$0")/test-lib.sh"

watch=$out/watch.jsonl
start /bin/bash -c "exec PromptProbe watch 900 >'$watch'"

now_shows() { # JQ_CONDITION
    [[ -s $watch ]] && tail -1 "$watch" | jq -e "$1" >/dev/null
}
expect() { # SECONDS JQ_CONDITION WHAT
    wait_for "$1" now_shows "$2" || fail "not seen: $3. Last: $(tail -1 "$watch" | cut -c1-1000)"
    say "$3, at $(tail -1 "$watch" | jq .seconds) s"
}
never_hidden() {
    ! jq -e 'any(.prompts[]; .hidden)' "$watch" | grep -q true || fail "a prompt was taken for hidden"
}

# KIND PROGRAM COMMAND... behind the lock: seen, named, and gone again.
behind_lock() {
    local kind=$1 program=$2
    shift 2
    start "$@"
    expect 40 ".locked and (.complete | not) and (.prompts | length) == 1 and .prompts[0].kind == \"$kind\"
        and .prompts[0].program == \"$program\" and .prompts[0].confidence == \"certain\"" "$kind behind the lock"
    end_prompts
    expect 15 '.locked and .prompts == []' "$kind gone behind the lock"
    stop "$started"
    tccutil reset All co.sstools.PromptLab >/dev/null
    # Known only after it has been started once.
    tccutil reset All co.sstools.LabHost >/dev/null 2>&1
}

expect 10 '.locked == false and .complete and .prompts == []' "a clear screen"
case ${1-} in
raised-before)
    number=0
    for kind in camera keychain admin-password accessibility; do
        start scripts/guest/promptlab.sh "$kind"
        expect 30 "(.prompts | length) == $((number += 1))" "$kind"
    done
    start scripts/guest/gatekeeper.sh blocked
    expect 30 '(.prompts | length) == 5 and all(.prompts[]; .confidence == "certain")' "all five, unlocked"
    lock_screen
    expect 5 '.locked and (.complete | not) and (.prompts | length) == 5' "all five, locked"
    wait_for 90 has_shield || fail "the display did not go off"
    sleep 12
    expect 1 '.locked and (.prompts | length) == 5' "all five, with the display off"
    # When the program that asked for the password ends, that prompt goes, while the
    # program that draws it stays for the keychain prompt.
    agent=$(pgrep -x SecurityAgent)
    pkill -9 -x PromptLab
    expect 10 '.locked and ([.prompts[].kind] | (index("password") | not) and index("keychain"))' "the password prompt gone, locked"
    [[ -n $agent && $(pgrep -x SecurityAgent) == "$agent" ]] || fail "SecurityAgent has ended"
    end_prompts
    expect 15 '.locked and .prompts == []' "all gone, locked"
    never_hidden
    say "five prompts kept behind the lock, and seen to end"
    ;;
raised-while)
    lock_screen
    behind_lock local-network PromptLab scripts/guest/promptlab.sh local-network
    behind_lock camera PromptLab scripts/guest/promptlab.sh camera
    behind_lock password PromptLab scripts/guest/promptlab.sh admin-password
    display_off
    say "display off"
    behind_lock folder LabHost open -n -W ~/verify-bin/LabHost.app --args /bin/ls "$HOME/Desktop"
    for kind in contacts calendar camera microphone; do
        behind_lock "$kind" PromptLab scripts/guest/promptlab.sh "$kind"
    done
    behind_lock automation PromptLab scripts/guest/promptlab.sh apple-events
    behind_lock accessibility PromptLab scripts/guest/promptlab.sh accessibility
    behind_lock screen-recording PromptLab scripts/guest/promptlab.sh screen-recording
    behind_lock input-monitoring PromptLab scripts/guest/promptlab.sh input-monitoring
    behind_lock keychain PromptLab scripts/guest/promptlab.sh keychain
    behind_lock password PromptLab scripts/guest/promptlab.sh admin-password
    behind_lock gatekeeper co.sstools.GatekeeperSample scripts/guest/gatekeeper.sh blocked
    has_shield || fail "the display came on"
    never_hidden
    say "15 prompts seen, named and gone behind the lock"
    ;;
unlock)
    start scripts/guest/promptlab.sh camera
    expect 30 '.prompts[0].kind == "camera"' "camera, unlocked"
    window=$(tail -1 "$watch" | jq '.prompts[0].windowID')
    display_off
    expect 5 ".locked and .prompts[0].windowID == $window" "the same, locked"
    display_on
    expect 5 "(.locked | not) and .complete and .prompts[0].windowID == $window" "the same, unlocked"
    prompt-ui dismiss
    expect 5 '.prompts == [] and .complete' "refused"
    never_hidden
    say "the same prompt before, during and after a lock"
    ;;
*) exit 64 ;;
esac
