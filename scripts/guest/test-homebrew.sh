#!/bin/bash
# Install the Homebrew formula from a throwaway tap, and test it.
#
# It builds the released archive that the formula names, not this source, so the
# tag must be on GitHub. Run it in a VM through scripts/run-tests-vm.sh:
#
#   scripts/run-tests-vm.sh -- scripts/guest/test-homebrew.sh
#
# Only --help and --version are used, so nothing looks at the screen.

set -euo pipefail
cd "$(dirname "$0")/../.."
[[ $(sysctl -n kern.hv_vmm_present) == 1 ]] || { echo "This runs only in a VM." >&2; exit 2; }
formula=$PWD/issues/0034/windows-cli.rb
export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ANALYTICS=1 HOMEBREW_NO_INSTALL_CLEANUP=1

brew --version
brew tap-new --no-git local/check
tap=$(brew --repository local/check)
mkdir -p "$tap/Formula"
cp "$formula" "$tap/Formula/"
brew style local/check/windows-cli
brew audit --strict --online --formula local/check/windows-cli
brew install --build-from-source --verbose local/check/windows-cli
brew test --verbose local/check/windows-cli

prefix=$(brew --prefix)
version=$(brew list --versions windows-cli | awk '{ print $2 }')
for tool in windows promptwatch; do
    found=$("$prefix/bin/$tool" --version)
    echo "$tool $found"
    [[ $found == "$version" ]] || { echo "$tool is not version $version" >&2; exit 1; }
done
[[ ! -e $prefix/bin/shotd ]] || { echo "shotd was installed too" >&2; exit 1; }
brew list windows-cli
brew uninstall windows-cli
echo "homebrew: all checks passed"
