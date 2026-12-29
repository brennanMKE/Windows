#!/bin/bash
# Run this project's tests in a disposable macOS VM.
#
# Usage: scripts/run-tests-vm.sh [--working-tree] [--sip] [--] [COMMAND...]
#
#   --working-tree  test the files as they are now, with untracked files that
#                   are not ignored. The default is the last commit.
#   --sip           turn on System Integrity Protection in the clone first. The
#                   image has it off, and file-access prompts then never appear.
#   COMMAND         run this at the package's root in the guest instead of
#                   `swift test`. It can leave files in ~/out.
#
# Results go to build/vm/<run ID>/: output.log, guest.txt (versions and SIP
# status), tcc-grants.txt (privacy grants that the image already holds), and
# whatever the guest left in ~/out.
#
# The exit code is the command's own. 125 means that the VM failed and the
# command's result is unknown, and 124 that it ran out of time (VM_TIMEOUT
# seconds, 1800 by default). `swift test` that runs no tests is a failure.

set -uo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd) || exit 125
# shellcheck source=scripts/vm-lib.sh
source "$repo/scripts/vm-lib.sh"

infra() {
    vm_log "INFRA: $*"
    exit 125
}

source_tree=HEAD
sip=
while (($#)); do
    case $1 in
    --working-tree) source_tree=working ;;
    --sip) sip=1 ;;
    -h | --help)
        sed -n '2,/^$/s/^# \{0,1\}//p' "$0"
        exit 0
        ;;
    --)
        shift
        break
        ;;
    -*)
        echo "Unknown option: $1" >&2
        exit 64
        ;;
    *) break ;;
    esac
    shift
done
(($#)) || set -- swift test

vm_init || infra "could not set up the run"
out="$repo/build/vm/$VM_CLONE"
share="$VM_TMP/share"
mkdir -p "$out" "$share" || infra "could not create the run's folders"

# One archive, because the share does not pass symbolic links through.
if [[ $source_tree == HEAD ]]; then
    vm_log "Source: commit $(git -C "$repo" rev-parse --short HEAD)"
    git -C "$repo" archive -o "$share/src.tar" HEAD || infra "could not export the commit"
else
    vm_log "Source: working tree"
    (
        cd "$repo" &&
            git ls-files -z --cached --others --exclude-standard |
            while IFS= read -r -d '' file; do
                if [[ -e $file || -L $file ]]; then printf '%s\0' "$file"; fi
            done | COPYFILE_DISABLE=1 tar --null -T - -cf "$share/src.tar"
    ) || infra "could not export the working tree"
fi

vm_start "$share" || infra "could not start the VM"

# shellcheck disable=SC2016
vm_exec 120 /bin/zsh -c 'mkdir -p ~/src ~/out && tar -x -C ~/src -f "$1/src.tar"' \
    zsh "$VM_SHARE" || infra "could not copy the source into the guest"

vm_exec 60 /bin/zsh -lc 'sw_vers; swift --version' >"$out/guest.txt" 2>&1 ||
    infra "could not read the guest's versions"
vm_record_grants "$out/tcc-grants.txt" || infra "could not read the guest's privacy grants"
if [[ -n $sip ]]; then
    # Built before the restart, because the first use of Swift after SIP is
    # turned on takes minutes. A command that needs only the products skips that.
    vm_exec_logged "$out/build.log" 600 /bin/zsh -lc 'cd ~/src && swift build' ||
        infra "could not build before turning on SIP"
    vm_enable_sip || infra "could not turn on SIP"
fi

vm_exec 20 /usr/bin/csrutil status >>"$out/guest.txt" ||
    infra "could not read the guest's SIP status"
cat "$out/guest.txt" >&2

vm_log "Running: $*"
rc=0
# shellcheck disable=SC2016
vm_exec_logged "$out/output.log" "${VM_TIMEOUT:-1800}" \
    /bin/zsh -lc 'cd ~/src && "$@"' zsh "$@" || rc=$?

# A dead guest also makes the command fail. Do not blame the code for that.
if ((rc != 0 && rc != 124)); then
    vm_exec 20 /usr/bin/true || infra "the guest was lost while the command ran"
fi
vm_copy_out out "$out" || infra "could not copy the results out"

if [[ "$1 ${2-}" == "swift test" ]] && ((rc == 0)) &&
    ! grep -Eq 'Test run with [1-9][0-9]* tests?.* passed|Executed [1-9][0-9]* tests?, with 0 failures' "$out/output.log"; then
    vm_log "No tests ran"
    rc=1
fi
vm_log "Exit code $rc after $SECONDS s. Results: build/vm/$VM_CLONE"
exit "$rc"
