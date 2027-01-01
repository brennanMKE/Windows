#!/bin/bash
# What can be read of each kind of prompt, for issue 0027. The research/reading-* scenarios.
#
#   reading.sh unlocked    each kind on a clear screen
#   reading.sh locked      each kind behind a lock, and the camera with the display off
#
# For each, PromptReader leaves KIND/report.json and a picture of the prompt's window.
# It fails only if a prompt did not come up or was not read. What the sources say is the
# result of the research, and not a reason to fail.

# shellcheck source=scripts/guest/test-lib.sh
source "$(dirname "$0")/test-lib.sh"
state=${1:?unlocked or locked}
trap 'stop_all; tccutil reset All co.sstools.PromptLab >/dev/null 2>&1' EXIT

none_is_open() { PromptProbe 2>/dev/null | jq -e '.prompts == []' >/dev/null; }
one_is_named() { PromptProbe 2>/dev/null | jq -e '.prompts | length == 1 and .[0].confidence == "certain"' >/dev/null; }
count=0
read_kind() { # NAME COMMAND...
    local name=$1 dir=$out/$1 tries=5
    shift
    mkdir -p "$dir"
    start "$@"
    wait_for 10 one_is_named || fail "$name: no prompt, or more than one: $(PromptProbe | cut -c1-500)"
    sleep 0.5 # let it finish appearing
    PromptReader "$dir" >"$dir/report.json" 2>"$dir/errors.log" || fail "$name: $(cat "$dir/errors.log")"
    jq -e '.prompts | length == 1' "$dir/report.json" >/dev/null || fail "$name was not read"
    say "$name: $(jq -c '.prompts[0] | {kind, texts: ([.elements[] | select(.role == "text")] | length),
        buttons: [.elements[] | select(.role == "button").text], ax: .accessibilityError,
        picture: (.pictureError // "\(.pictureWidth)x\(.pictureHeight)"),
        reasons: [.recognitions[] | .comparison.reasons | join("+")]}' "$dir/report.json")"
    if [[ $state == unlocked ]]; then
        until none_is_open; do
            ((tries-- > 0)) || fail "$name did not go away"
            prompt-ui dismiss
            sleep 0.7
        done
    else
        end_prompts
        wait_for 15 none_is_open || fail "$name did not go away"
    fi
    stop "$started"
    tccutil reset All co.sstools.PromptLab >/dev/null 2>&1
    tccutil reset All co.sstools.LabHost >/dev/null 2>&1
    count=$((count + 1))
}

case $state in
unlocked) ;;
locked) lock_screen ;;
*) exit 64 ;;
esac
# First, because nothing but a new clone makes macOS ask for it again.
read_kind local-network scripts/guest/promptlab.sh local-network
for kind in camera microphone contacts calendar desktop apple-events accessibility keychain admin-password; do
    read_kind "$kind" scripts/guest/promptlab.sh "$kind"
done
# The command that asks is not the program that the prompt names.
read_kind folder-by-ls open -n -W ~/verify-bin/LabHost.app --args /bin/ls "$HOME/Desktop"
for kind in first-open blocked damaged; do
    read_kind "gatekeeper-$kind" scripts/guest/gatekeeper.sh "$kind"
done
if [[ $state == locked ]]; then
    display_off
    read_kind camera-display-off scripts/guest/promptlab.sh camera
fi
say "$count prompts read, $state"
