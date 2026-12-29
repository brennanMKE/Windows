#!/bin/bash
# Check that install.sh can replace shotd while it runs.
#
# Run it through scripts/run-tests-vm.sh, never directly on a Mac:
#
#   scripts/run-tests-vm.sh -- scripts/guest/test-install.sh
#
# It installs to the guest's ~/bin, loads shotd as a LaunchAgent, and asks it
# only for window lists. shotd is signed ad hoc, so no key is needed.

if [[ $(/usr/sbin/sysctl -n kern.hv_vmm_present) != 1 ]]; then
    echo "This installs shotd, so it runs only in a VM." >&2
    exit 2
fi
cd "$(dirname "$0")/../.." || exit 2
out=~/out
mkdir -p "$out"
failures=0
label=co.sstools.shotd
service="gui/$(id -u)/$label"

check() {
    local name=$1
    shift
    if "$@"; then
        echo "ok: $name"
    else
        echo "FAILED: $name"
        failures=$((failures + 1))
    fi
}

shotd_pid() { launchctl print "$service" | awk '$1 == "pid" { print $3; exit }'; }

# Does the running shotd answer a request?
answers() {
    local id="test-$RANDOM"
    echo '{"op":"list"}' >~/.shotd/requests/$id.tmp
    mv ~/.shotd/requests/$id.tmp ~/.shotd/requests/$id.json
    for _ in {1..20}; do
        sleep 0.5
        if [[ -f ~/.shotd/requests/$id.response.json ]]; then
            grep -Eq '"ok" ?: ?true' ~/.shotd/requests/$id.response.json
            return
        fi
    done
    return 1
}

no_temporary_files() { [[ -z $(find ~/bin -name '.*.??????') ]]; }

set_version() {
    sed -i '' -E "s/log\\(\"started[^;]*;/log(\"started $1;/" Sources/shotd/main.swift
    grep -q "started $1;" Sources/shotd/main.swift || exit 2
}

echo "== Replace shotd while it runs"
set_version old
SHOTD_IDENTITY=- ./install.sh >"$out/install-old.log" 2>&1
check "the first install exits 0" test $? = 0

mkdir -p ~/Library/LaunchAgents
plist=~/Library/LaunchAgents/$label.plist
plutil -create xml1 "$plist"
plutil -insert Label -string "$label" "$plist"
plutil -insert ProgramArguments -json "[\"$HOME/bin/shotd\"]" "$plist"
plutil -insert RunAtLoad -bool true "$plist"
plutil -insert StandardErrorPath -string "$out/shotd.log" "$plist"
launchctl bootstrap "gui/$(id -u)" "$plist" || exit 2
sleep 2
old_pid=$(shotd_pid)
check "the old version runs" grep -q 'started old;' "$out/shotd.log"
check "the old version answers" answers

set_version new
SHOTD_IDENTITY=- ./install.sh >"$out/install-new.log" 2>&1
check "the second install exits 0" test $? = 0
check "no temporary file is left" no_temporary_files
sleep 3
check "the same process still runs" test "$(shotd_pid)" = "$old_pid"
check "it still answers" answers
check "the script did not restart it" test "$(grep -c started "$out/shotd.log")" = 1

restart=$(grep -o 'launchctl kickstart.*' "$out/install-new.log")
echo "printed restart command: $restart"
eval "$restart"
sleep 2
check "a new process runs after the restart" test "$(shotd_pid)" != "$old_pid"
check "it is the new version" grep -q 'started new;' "$out/shotd.log"
check "the new version answers" answers
codesign -d -vv ~/bin/shotd 2>&1 | grep -E '^(Identifier|Signature)'
launchctl bootout "$service"

echo "failed checks: $failures"
((failures == 0))
