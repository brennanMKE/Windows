#!/bin/bash
# Build the two released tools as the Homebrew formula does, and start each once.
#
# Run it through scripts/run-tests-vm.sh, which gives it a clean export of the commit:
#
#   scripts/run-tests-vm.sh -- scripts/guest/test-release-build.sh
#
# Only --help and --version are used, so nothing looks at the screen.

set -euo pipefail
cd "$(dirname "$0")/../.."
[[ ! -e .build ]] || { echo "This is not a clean export." >&2; exit 2; }

for product in windows promptwatch; do
    swift build --disable-sandbox -c release --product "$product"
done
bin=$(swift build --disable-sandbox -c release --show-bin-path)
"$bin/windows" --help
echo "windows $("$bin/windows" --version)"
echo "promptwatch $("$bin/promptwatch" --version)"
# What was not asked for is not built: neither the agent nor the test tools.
for other in shotd PromptLab PromptProbe; do
    [[ ! -e $bin/$other ]] || { echo "$other was built too" >&2; exit 1; }
done
