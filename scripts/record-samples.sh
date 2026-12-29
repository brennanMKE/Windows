#!/bin/bash
# Record what macOS shows and logs while each kind of prompt is up, in a
# disposable macOS VM, as fixtures for the tests.
#
# Usage: scripts/record-samples.sh [--working-tree] [--out DIR]
#
#   --working-tree  use the files as they are now. The default is the last
#                   commit.
#   --out DIR       default: Tests/WindowKitTests/PromptSamples. The samples go
#                   to DIR/macOS-<version>/, which is replaced.
#
# It takes ten to fifteen minutes and two clones, because a locked clone is not
# unlocked again. Each sample is a folder unlocked/NAME or locked/NAME:
#
#   sample.json        "prompts" that are up in windows.json, by kind and program,
#                      and "promptsAfter"; the macOS version; whether SIP was on;
#                      and how the prompt ended: "refused" with its button,
#                      "allowed", "killed" with the program that draws it, or ""
#   windows.json       `windows --json` while the prompt is up
#   windows-after.json the same when it is gone
#   raised.log         log lines until windows.json was saved, from `log show
#                      --info --debug --style compact`
#   ended.log          log lines from then on, so from the answer
#
# locked/raised-before also has windows-unlocked.json, from before the lock, and
# windows-later.json, from when the display was turned off.
#
# scripts/guest/sanitize-sample.pl removes names, home folders, addresses and
# other programs' windows inside the VM. Still read the result before it is
# committed: this repository is public.
#
# Exit codes: 0 all recorded, 1 a sample failed, 125 the VM failed, 64 wrong usage.

set -uo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd) || exit 125
# shellcheck source=scripts/vm-lib.sh
source "$repo/scripts/vm-lib.sh"

infra() {
    vm_log "INFRA: $*"
    exit 125
}

source_tree=HEAD
dest=$repo/Tests/WindowKitTests/PromptSamples
while (($#)); do
    case $1 in
    --working-tree) source_tree=working ;;
    --out)
        (($# > 1)) || { echo "--out needs a value" >&2; exit 64; }
        dest=$2
        shift
        ;;
    -h | --help)
        sed -n '2,/^$/s/^# \{0,1\}//p' "$0"
        exit 0
        ;;
    *)
        echo "Unknown argument: $1" >&2
        exit 64
        ;;
    esac
    shift
done

vm_init || infra "could not set up the run"
share="$VM_TMP/share"
src="$repo/build/verify/src"
mkdir -p "$share" || infra "could not create the run's folder"
vm_export_source "$repo" "$source_tree" "$share/src.tar" || infra "could not export the source"
rm -rf "$src"
if ! mkdir -p "$src" || ! tar -x -C "$src" -f "$share/src.tar"; then infra "could not unpack the source"; fi
vm_log "Building"
vm_build_tools "$src" "$repo/build/verify/build" "$share/bin" >"$VM_TMP/build.log" 2>&1 || {
    tail -20 "$VM_TMP/build.log" >&2
    exit 1
}

record() { # reminder|unlocked|locked
    local rc=0
    vm_log "Recording: $1"
    # shellcheck disable=SC2016
    vm_exec 1500 /bin/zsh -c '"$HOME/src/scripts/guest/record.sh" "$1" "$HOME/samples"' zsh "$1" || rc=$?
    ((rc == 0)) && return
    vm_exec 20 /usr/bin/true || infra "the guest was lost"
    vm_copy_out samples "$repo/build/samples-incomplete"
    vm_log "Could not record all samples (code $rc). The others: build/samples-incomplete"
    exit 1
}
unpack() {
    # shellcheck disable=SC2016
    vm_exec 90 /bin/zsh -c 'mkdir -p ~/src ~/verify-bin && tar -x -C ~/src -f "$1/src.tar" &&
        cp -R "$1"/bin/* ~/verify-bin/' zsh "$VM_SHARE" || infra "could not prepare the guest"
}
turn_on_sip() {
    if ! vm_enable_sip || ! vm_prepare_guest again; then infra "could not turn on SIP"; fi
}

vm_start "$share" || infra "could not start the VM"
unpack
record reminder
# The reminder has been answered, and does not come up again.
vm_exec 30 /bin/zsh -c 'pkill -x Safari; true'
turn_on_sip
record unlocked
vm_copy_out samples "$VM_TMP/samples" || infra "could not copy the samples out"

vm_replace || infra "could not start the second VM"
vm_prepare_guest first || infra "could not prepare the guest"
turn_on_sip
record locked
vm_copy_out samples "$VM_TMP/samples" || infra "could not copy the samples out"

version=$(find "$VM_TMP/samples" -name sample.json -exec jq -r .macOS {} + | sort -u)
[[ $version =~ ^[0-9.]+$ ]] || infra "no macOS version, or more than one: $version"
rm -rf "${dest:?}/macOS-$version"
mkdir -p "$dest" && mv "$VM_TMP/samples" "$dest/macOS-$version" || exit 1
vm_log "$(find "$dest/macOS-$version" -name sample.json | wc -l | tr -d ' ') samples in $SECONDS s: $dest/macOS-$version"
vm_log "Now run swift test, and read the samples before you commit them."
