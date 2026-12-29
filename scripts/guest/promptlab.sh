#!/bin/bash
# Start PromptLab for one kind of prompt, and wait until it has its answer.
#
# Usage: scripts/guest/promptlab.sh KIND
#
# The trigger of the promptlab-* scenarios. `open` starts the app, so macOS
# charges the request to PromptLab and not to the guest agent. PromptLab's log
# is printed at the end, also when this script is stopped while it waits. Exits
# 0 if PromptLab got an answer, whatever it was.

if [[ $(/usr/sbin/sysctl -n kern.hv_vmm_present) != 1 ]]; then
    echo "This raises a permission prompt, so it runs only in a VM." >&2
    exit 2
fi
kind=${1:?which kind?}
work=$(mktemp -d) || exit 2
log=$work/promptlab.jsonl
disk=''

finish() {
    local pid
    pid=$(jq -r .pid "$log" 2>/dev/null | head -1)
    [[ -n $pid ]] && kill "$pid" 2>/dev/null
    [[ -n $disk ]] && hdiutil detach -force "$disk" >/dev/null 2>&1
    cat "$log"
    rm -rf "$work"
}
trap finish EXIT
trap 'exit 143' TERM

arguments=("$kind")
if [[ $kind == removable-volumes ]]; then
    # An image made from a folder, so that nothing but PromptLab touches the
    # mounted volume.
    mkdir "$work/files"
    echo "sample" >"$work/files/sample.txt"
    hdiutil create -quiet -srcfolder "$work/files" -volname PromptLabSample "$work/sample.dmg" &&
        hdiutil attach -nobrowse "$work/sample.dmg" >"$work/attach.txt" || exit 2
    disk=$(awk 'NR == 1 { print $1 }' "$work/attach.txt")
    arguments+=(--path /Volumes/PromptLabSample)
fi

: >"$log"
open -n -W --stdout "$log" --stderr "$work/stderr.txt" ~/verify-bin/PromptLab.app --args "${arguments[@]}"
cat "$work/stderr.txt" >&2 2>/dev/null
grep -q '"event":"answered"' "$log"
