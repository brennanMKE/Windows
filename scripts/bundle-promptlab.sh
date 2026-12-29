#!/bin/bash
# Make PromptLab.app from a built binary, signed ad hoc.
#
# Usage: scripts/bundle-promptlab.sh BINARY DEST_DIR [NAME]
#
# macOS needs a bundle with an ID and usage descriptions before it shows some
# prompts. Ad-hoc signing uses no certificate and no keychain. This starts
# nothing, and the app itself refuses to run outside a VM. With NAME, the bundle
# is NAME.app with the ID co.sstools.NAME and the same descriptions.

set -euo pipefail
(($# == 2 || $# == 3)) || { sed -n '2,/^$/s/^# \{0,1\}//p' "$0"; exit 64; } >&2

name=${3:-PromptLab}
app=$2/$name.app
plist=$app/Contents/Info.plist
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$1" "$app/Contents/MacOS/$name"
sed "s/PromptLab</$name</; s/PromptLab test/$name test/" "$(dirname "$0")/../Sources/PromptLab/Info.plist" >"$plist"
codesign --force --sign - "$app"
