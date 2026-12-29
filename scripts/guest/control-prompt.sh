#!/bin/bash
# Control for prompt tests: does macOS ask before this guest's Desktop is read?
#
# Run it through scripts/run-tests-vm.sh, never directly on a Mac:
#
#   scripts/run-tests-vm.sh --sip -- scripts/guest/control-prompt.sh   # prompt
#   scripts/run-tests-vm.sh -- scripts/guest/control-prompt.sh         # none
#
# Exits 0 if the prompt appeared and 1 if it did not. A run that expects
# prompts proves nothing unless this one appears. It leaves the window lists,
# the privacy log and a screenshot in ~/out, and the prompt unanswered.

if [[ $(/usr/sbin/sysctl -n kern.hv_vmm_present) != 1 ]]; then
    echo "This raises a permission prompt, so it runs only in a VM." >&2
    exit 2
fi
cd "$(dirname "$0")/../.." || exit 2
out=~/out
mkdir -p "$out"

windows=.build/debug/windows
if [[ ! -x $windows ]]; then
    swift build --product windows || exit 2
fi
owner=com.apple.UserNotificationCenter
prompt_windows() { "$windows" --json --bundle-id "$owner"; }

"$windows" --json >"$out/windows-before.json"
if [[ $(prompt_windows) == *windowID* ]]; then
    echo "A prompt is already on the screen, so this check proves nothing."
    exit 2
fi

csrutil status
echo "Listing ~/Desktop"
started=$(date '+%Y-%m-%d %H:%M:%S')
ls ~/Desktop >"$out/ls.txt" 2>&1 &
reader=$!

# The access waits for the answer, so a prompt keeps the reader alive.
prompt=no
for _ in {1..20}; do
    sleep 0.5
    if [[ $(prompt_windows) == *windowID* ]]; then
        prompt=yes
        sleep 1 # let it finish appearing
        break
    fi
done
"$windows" --json >"$out/windows-after.json"
kill -0 "$reader" 2>/dev/null && state="still waiting" || state="finished"
echo "prompt: $prompt, reader: $state"
prompt_windows

/usr/bin/log show --start "$started" --info --debug --style compact --predicate \
    'process == "tccd" AND eventMessage CONTAINS "kTCCServiceSystemPolicyDesktopFolder"' \
    >"$out/tccd.log" 2>&1
echo "tccd lines about the Desktop folder: $(grep -c kTCCService "$out/tccd.log")"
grep AUTHREQ_PROMPTING "$out/tccd.log"

# Last, because taking a screenshot can raise a prompt of its own.
/usr/sbin/screencapture -x "$out/screen.png"
sleep 2
"$windows" --json >"$out/windows-after-screenshot.json"

kill "$reader" 2>/dev/null
[[ $prompt == yes ]]
