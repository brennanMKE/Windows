#!/bin/bash
# Make PromptLab.app from a built binary, signed ad hoc.
#
# Usage: scripts/bundle-promptlab.sh BINARY DEST_DIR
#
# macOS needs a bundle with an ID and usage descriptions before it shows some
# prompts. Ad-hoc signing uses no certificate and no keychain. This starts
# nothing, and the app itself refuses to run outside a VM.

set -euo pipefail
(($# == 2)) || { sed -n '2,/^$/s/^# \{0,1\}//p' "$0"; exit 64; } >&2

app=$2/PromptLab.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$1" "$app/Contents/MacOS/PromptLab"
cp "$(dirname "$0")/../Sources/PromptLab/Info.plist" "$app/Contents/Info.plist"
codesign --force --sign - "$app"
