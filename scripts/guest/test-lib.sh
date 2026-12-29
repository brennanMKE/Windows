# shellcheck shell=bash
# test-lib.sh -- what the `test` scenarios share. Sourced in the guest, never run.
#
#   say TEXT...              a line for the log; the last one is reported
#   fail TEXT...             the same, and the test ends with 1
#   wait_for SECONDS CMD...  until it succeeds
#   start CMD...             in the background, in a process group of its own; the PID
#                            is in $started. All are ended when the test ends
#   stop PID                 end one of them and what it started
#   lock_screen              for good: only a password would unlock it
#   display_off, display_on  the first also locks the screen, and the second undoes
#                            that, because the image asks for no password after sleep
#   end_prompts              behind a lock nothing can press a button, so end the
#                            programs that draw prompts. macOS starts them again

if [[ $(/usr/sbin/sysctl -n kern.hv_vmm_present) != 1 ]]; then
    echo "This raises prompts and locks the screen, so it runs only in a VM." >&2
    exit 2
fi
cd "$(dirname "${BASH_SOURCE[0]}")/../.." || exit 2
PATH=$HOME/verify-bin:$PATH
out=${TEST_OUT:?set by scenario.sh}
jobs=()

say() { echo "$(date +%T) $*"; }
fail() {
    say "FAILED: $*"
    exit 1
}

wait_for() {
    local tries=$(($1 * 10))
    shift
    until "$@"; do
        ((tries-- > 0)) || return 1
        sleep 0.1
    done
}

start() {
    set -m
    "$@" >>"$out/jobs.log" 2>&1 </dev/null &
    started=$!
    set +m
    jobs+=("$started")
}
stop() {
    kill -- "-$1" 2>/dev/null
    wait "$1" 2>/dev/null
}
stop_all() {
    local job
    for job in ${jobs[@]+"${jobs[@]}"}; do stop "$job"; done
}
trap stop_all EXIT
trap 'exit 143' TERM

is_locked() { [[ $(ioreg -n Root -d1 -a) == *CGSSessionScreenIsLocked* ]]; }
is_unlocked() { ! is_locked; }
lock_screen() { # vm-screen checks for a VM too
    vm-screen lock || fail "could not lock"
    wait_for 10 is_locked || fail "the screen did not lock"
}
has_shield() { windows --json | jq -e 'any(.[]; .title == "Display 1 Shield")' >/dev/null; }
# Whatever declares the user active, at that moment or just after it, keeps the display on or
# turns it on again. So ask once more, and say who it was.
display_off() {
    [[ $(/usr/sbin/sysctl -n kern.hv_vmm_present) == 1 ]] || exit 2
    pmset displaysleepnow
    if ! wait_for 10 has_shield; then
        say "the display is still on, once more"
        pmset -g assertions
        pmset -g log | grep -E "Display is turned|UserIsActive" | tail -20
        pmset displaysleepnow
        wait_for 10 has_shield || fail "the display did not go off"
    fi
    # In a VM the lock shows up to 25 ms after the shield.
    wait_for 2 is_locked || fail "the display is off and the screen is not locked"
}
display_on() {
    caffeinate -u -t 2
    wait_for 10 is_unlocked || fail "the screen did not unlock"
}

end_prompts() {
    pkill -9 -x UserNotificationCenter
    pkill -9 -x SecurityAgent
    pkill -9 -x CoreServicesUIAgent
    pkill -9 -x universalAccessAuthWarn
    return 0
}
