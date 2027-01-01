#!/bin/bash
# Install an older windows-cli from the published tap, upgrade it, and test it.
#
# Run it in a VM through scripts/run-tests-vm.sh, after the tap was pushed:
#
#   scripts/run-tests-vm.sh -- scripts/guest/test-homebrew-upgrade.sh TAP_COMMIT OLD NEW
#
# TAP_COMMIT is a commit of the tap in which the formula has the version OLD.
# Then windows-cli is removed and installed anew. Only --help and --version are
# used, so nothing looks at the screen.

set -euo pipefail
[[ $(sysctl -n kern.hv_vmm_present) == 1 ]] || { echo "This runs only in a VM." >&2; exit 2; }
(($# == 3)) || { echo "Usage: $0 TAP_COMMIT OLD NEW" >&2; exit 64; }
commit=$1 old=$2 new=$3
export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ANALYTICS=1 HOMEBREW_NO_INSTALL_CLEANUP=1
formula=brennanmke/tap/windows-cli

check() {
    local tool found
    for tool in windows promptwatch; do
        found=$("$(brew --prefix)/bin/$tool" --version)
        echo "$tool $found"
        [[ $found == "$1" ]] || { echo "$tool is not version $1" >&2; exit 1; }
    done
}

brew tap brennanmke/tap
tap=$(brew --repository brennanmke/tap)
git -C "$tap" fetch --quiet --unshallow 2>/dev/null || true
published=$(git -C "$tap" rev-parse HEAD)
git -C "$tap" checkout --quiet "$commit"
brew install "$formula"
check "$old"

git -C "$tap" checkout --quiet "$published"
brew upgrade "$formula"
check "$new"
brew test "$formula"

brew uninstall --force "$formula"
brew install "$formula"
check "$new"
brew test "$formula"
echo "homebrew upgrade: all checks passed"
