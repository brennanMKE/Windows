# shellcheck shell=bash
# vm-lib.sh -- run things in a disposable clone of the shared macOS test VM.
#
# Sourced, never run. A script that uses it calls, in this order:
#
#   vm_init                      traps, run ID, sweep of dead runs' clones
#   vm_start SHARE_DIR           lease, clone, boot; SHARE_DIR is read-only in
#                                the guest at $VM_SHARE. VM_DISPLAY, such as
#                                3200x2000, gives this and later clones that screen
#   vm_export_source REPO HEAD|working FILE   tar of the commit or the files now
#   vm_exec SECONDS CMD...       run a command in the guest; 124 on timeout
#   vm_exec_logged FILE SECONDS CMD...   the same, with output also in FILE
#   vm_restart                   shut the clone down and boot it again
#   vm_record_grants FILE        save the guest's privacy grants; before SIP
#   vm_enable_sip                turn SIP on in the clone, restart, and check
#   vm_replace                   delete the clone and boot a new one, under the
#                                same lease; grants and SIP start over
#   vm_build_tools SRC BUILD_DIR BIN_DIR   build SRC on the host and put the
#                                tools for the guest into BIN_DIR
#   vm_prepare_guest first|again   put src.tar and bin/ from the share in place
#                                and clear the guest's screen; after each boot
#   vm_copy_out NAME DIR         copy the contents of ~/NAME out of the guest
#   vm_cleanup                   runs by itself on every exit
#
# Functions return non-zero and print the reason when the VM is at fault, so a
# caller can tell that apart from a failure of the code it is testing.
#
# The golden image is only ever a clone source. Everything here acts on
# $VM_CLONE, which must have this file's own run-ID shape.

VM_NAME_PATTERN='^windows-[0-9]{8}-[0-9]{6}-([0-9]+)$'
# Only used inside the guest, by callers.
# shellcheck disable=SC2034
VM_SHARE='/Volumes/My Shared Files/run'
VM_XCODE=${VM_XCODE:-27.0}
VM_LEASE_TIMEOUT=${VM_LEASE_TIMEOUT:-1800}
VM_BOOT_TIMEOUT=${VM_BOOT_TIMEOUT:-180}

VM_CLONE='' VM_TMP='' VM_SHARE_DIR='' VM_LEASED='' VM_CREATED='' VM_RUN_PID='' VM_JOB=''

vm_log() { printf '==> %s\n' "$*" >&2; }

vm_init() {
    VM_CLONE="windows-$(date +%Y%m%d-%H%M%S)-$$"
    VM_TMP=$(mktemp -d "${TMPDIR:-/tmp}/$VM_CLONE.XXXXXX") || return 1
    trap vm_cleanup EXIT
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM
    vm_sweep
}

# A SIGKILL skips the cleanup, so remove clones whose run is gone. Only names
# with the exact run-ID shape count, and the last part is the run's process ID.
vm_sweep() {
    local name
    for name in $(tart list --source local --quiet); do
        [[ $name =~ $VM_NAME_PATTERN ]] || continue
        if ps -p "${BASH_REMATCH[1]}" >/dev/null 2>&1; then
            vm_log "Leaving $name: its run is still alive"
            continue
        fi
        vm_log "Deleting $name: its run is gone"
        tart stop "$name" >/dev/null 2>&1
        tart delete "$name"
        # The folder has the name of the run's first clone.
        rm -rf "${TMPDIR:-/tmp}"/windows-????????-??????-"${BASH_REMATCH[1]}".??????
    done
    return 0
}

# Wait for the background job VM_JOB, for at most $1 seconds. Polling instead
# of a plain foreground command lets a signal end the run within a moment.
vm_wait_job() {
    local deadline=$((SECONDS + $1)) rc=0
    while kill -0 "$VM_JOB" 2>/dev/null; do
        if ((SECONDS >= deadline)); then
            kill "$VM_JOB" 2>/dev/null
            wait "$VM_JOB" 2>/dev/null
            VM_JOB=''
            return 124
        fi
        sleep 0.2
    done
    wait "$VM_JOB" || rc=$?
    VM_JOB=''
    return "$rc"
}

# One archive, because the share does not pass symbolic links through.
vm_export_source() {
    if [[ $2 == HEAD ]]; then
        vm_log "Source: commit $(git -C "$1" rev-parse --short HEAD)"
        git -C "$1" archive -o "$3" HEAD
        return
    fi
    vm_log "Source: working tree"
    (
        cd "$1" &&
            git ls-files -z --cached --others --exclude-standard |
            while IFS= read -r -d '' file; do
                if [[ -e $file || -L $file ]]; then printf '%s\0' "$file"; fi
            done | COPYFILE_DISABLE=1 tar --null -T - -cf "$3"
    )
}

vm_start() {
    VM_SHARE_DIR=$1

    vm_log "Waiting for a VM lease"
    VM_LEASED=1
    tart-lease acquire --label windows --pid $$ --timeout "$VM_LEASE_TIMEOUT" >"$VM_TMP/lease" &
    VM_JOB=$!
    vm_wait_job $((VM_LEASE_TIMEOUT + 60)) || { vm_log "No VM lease"; return 1; }
    vm_clone
}

vm_clone() {
    local golden
    # Asked for under the lease, because replacing the image takes every lease.
    golden=$(tart-golden require --xcode "$VM_XCODE") || return 1

    # Without TART_NO_AUTO_PRUNE, a clone may delete other projects' cached
    # images to make room.
    vm_log "Cloning $golden to $VM_CLONE"
    VM_CREATED=1
    TART_NO_AUTO_PRUNE=1 tart clone "$golden" "$VM_CLONE" || return 1
    if [[ -n ${VM_DISPLAY-} ]]; then
        tart set "$VM_CLONE" --display "$VM_DISPLAY" || return 1
    fi
    vm_boot
}

vm_replace() {
    vm_delete_clone || return 1
    # A new second, so that the name is new too.
    sleep 1
    VM_CLONE="windows-$(date +%Y%m%d-%H%M%S)-$$"
    vm_clone
}

vm_delete_clone() {
    if [[ -n $VM_CREATED && $VM_CLONE =~ $VM_NAME_PATTERN ]] &&
        tart list --source local --quiet | grep -qx "$VM_CLONE"; then
        vm_log "Deleting $VM_CLONE"
        tart stop --timeout 5 "$VM_CLONE" >/dev/null 2>&1
        [[ -n $VM_RUN_PID ]] && kill "$VM_RUN_PID" 2>/dev/null
        [[ -n $VM_RUN_PID ]] && wait "$VM_RUN_PID" 2>/dev/null
        tart delete "$VM_CLONE" || {
            vm_log "COULD NOT DELETE $VM_CLONE"
            return 1
        }
    fi
    VM_CREATED='' VM_RUN_PID=''
}

vm_run() {
    tart run "$VM_CLONE" --no-graphics --no-audio --no-clipboard \
        --dir=run:"$VM_SHARE_DIR":ro >"$VM_TMP/tart-run.log" 2>&1 &
    VM_RUN_PID=$!
}

vm_boot() {
    local deadline=$((SECONDS + VM_BOOT_TIMEOUT))
    vm_log "Booting $VM_CLONE"
    vm_run

    # Ready means that the desktop session is up, not only the guest agent.
    until vm_exec 10 /bin/sh -c \
        '[ "$(stat -f %Su /dev/console)" = "$(id -un)" ] && pgrep -x Dock' >/dev/null 2>&1; do
        if ! kill -0 "$VM_RUN_PID" 2>/dev/null; then
            # Just after a shutdown, macOS can still count the old VM against
            # its limit of two while another project has the second one.
            if grep -q 'exceeds the system limit' "$VM_TMP/tart-run.log" &&
                ((SECONDS < deadline)); then
                sleep 3
                vm_run
                continue
            fi
            vm_log "The VM stopped while booting:"
            cat "$VM_TMP/tart-run.log" >&2
            return 1
        fi
        if ((SECONDS >= deadline)); then
            vm_log "The guest desktop was not ready within $VM_BOOT_TIMEOUT s"
            return 1
        fi
        sleep 1
    done

    if [[ $(vm_exec 10 /usr/sbin/sysctl -n kern.hv_vmm_present) != 1 ]]; then
        vm_log "The target does not report that it is a virtual machine"
        return 1
    fi
}

vm_exec() {
    local limit=$1
    shift
    tart exec "$VM_CLONE" "$@" &
    VM_JOB=$!
    vm_wait_job "$limit"
}

vm_exec_logged() {
    local file=$1 limit=$2 rc=0 tee_pid
    shift 2
    rm -f "$VM_TMP/pipe"
    mkfifo "$VM_TMP/pipe" || return 1
    tee "$file" <"$VM_TMP/pipe" &
    tee_pid=$!
    vm_exec "$limit" "$@" >"$VM_TMP/pipe" 2>&1 || rc=$?
    wait "$tee_pid"
    return "$rc"
}

vm_restart() {
    local deadline=$((SECONDS + 120))
    vm_log "Restarting $VM_CLONE"
    # The connection may drop before the command reports success.
    vm_exec 30 sudo /sbin/shutdown -h now >/dev/null 2>&1
    while kill -0 "$VM_RUN_PID" 2>/dev/null; do
        if ((SECONDS >= deadline)); then
            vm_log "The guest did not shut down"
            return 1
        fi
        sleep 1
    done
    vm_boot
}

# Privacy (TCC) grants that the image already holds can hide a prompt too.
# auth_value 0 is denied, 2 is allowed. With SIP on, the databases are closed
# to everyone without Full Disk Access.
vm_record_grants() {
    # shellcheck disable=SC2016
    vm_exec 30 /bin/sh -c 'for home in "$HOME" ""; do
        [ -n "$home" ] && echo "== user database" || echo "== system database"
        sudo sqlite3 -readonly -header \
            "$home/Library/Application Support/com.apple.TCC/TCC.db" \
            "SELECT service, client, auth_value, auth_reason,
                indirect_object_identifier AS target
             FROM access ORDER BY service, client" || exit 1
    done' >"$1" 2>&1
}

# The shared image has SIP off, and then file-access prompts never appear.
# csrutil asks for confirmation and for the guest's account, on a terminal.
vm_enable_sip() {
    vm_log "Turning on SIP in $VM_CLONE"
    # shellcheck disable=SC2016
    vm_exec 120 /bin/sh -c '
        [ "$(/usr/sbin/sysctl -n kern.hv_vmm_present)" = 1 ] || exit 1
        exec /usr/bin/expect -c "$1"' sh '
        set timeout 60
        spawn sudo /usr/bin/csrutil enable
        expect {
            "y/n" { send "y\r"; exp_continue }
            "Authorized user" { send "admin\r"; exp_continue }
            "Password" { send "admin\r"; exp_continue }
            timeout { exit 1 }
            eof
        }
        exit [lindex [wait] 3]' >"$VM_TMP/csrutil.log" 2>&1 || {
        vm_log "csrutil failed:"
        cat "$VM_TMP/csrutil.log" >&2
        return 1
    }
    vm_restart || return 1
    if [[ $(vm_exec 10 /usr/bin/csrutil status) != *"status: enabled."* ]]; then
        vm_log "SIP is still off after the restart"
        return 1
    fi
}

# Nothing that is built runs on the host.
vm_build_tools() {
    local bin tool
    mkdir -p "$3" &&
        swift build --package-path "$1" --scratch-path "$2" &&
        bin=$(swift build --package-path "$1" --scratch-path "$2" --show-bin-path) &&
        find "$bin" -maxdepth 1 -type f -perm +111 ! -name '*.*' ! -name PromptLab -exec cp {} "$3/" \; &&
        "$1/scripts/bundle-promptlab.sh" "$bin/PromptLab" "$3" || return 1
    for tool in prompt-ui prompt-press screen-picture vm-screen lab-host; do
        swiftc -O -target arm64-apple-macosx26.0 "$1/scripts/guest/$tool.swift" -o "$3/$tool" || return 1
    done
    "$1/scripts/bundle-promptlab.sh" "$3/lab-host" "$3" LabHost && rm "$3/lab-host" &&
        # PromptLab as a command-line tool, for LabHost to start.
        cp "$bin/PromptLab" "$3/lab-tool" &&
        codesign --force --sign - --identifier co.sstools.lab-tool "$3/lab-tool"
}

vm_prepare_guest() {
    # shellcheck disable=SC2016
    vm_exec 90 /bin/zsh -c 'mkdir -p ~/src ~/verify ~/verify-bin && tar -x -C ~/src -f "$1/src.tar" &&
        cp -R "$1"/bin/* ~/verify-bin/ && ~/src/scripts/guest/scenario.sh prepare "$2"' \
        zsh "$VM_SHARE" "$1"
}

vm_copy_out() {
    mkdir -p "$2" || return 1
    # shellcheck disable=SC2016
    vm_exec 300 /bin/sh -c 'tar -C "$HOME/$1" -cf - .' sh "$1" >"$VM_TMP/out.tar" &&
        tar -x -C "$2" -f "$VM_TMP/out.tar"
}

vm_cleanup() {
    local rc=$? lease
    trap - EXIT
    trap '' HUP INT TERM
    [[ -n $VM_JOB ]] && kill "$VM_JOB" 2>/dev/null

    vm_delete_clone
    if [[ -n $VM_LEASED ]]; then
        lease=$(cat "$VM_TMP/lease" 2>/dev/null)
        [[ -n $lease ]] && tart-lease release --id "$lease"
    fi
    rm -rf "$VM_TMP"
    exit "$rc"
}
