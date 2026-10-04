#!/bin/zsh

set -e

# Build in release mode
echo "Building windows CLI..."
swift build -c release

# Check if build succeeded
if [ ! -f ".build/release/windows" ]; then
    echo "Error: Build failed or binary not found" >&2
    exit 1
fi

# Create bin directory if it doesn't exist
mkdir -p ~/bin

# Copy executable
cp ./.build/release/windows ~/bin/
chmod +x ~/bin/windows

# shotd is the screenshot agent. It is installed here but NOT loaded: it only
# works as a LaunchAgent inside an Aqua session, and it needs Screen Recording
# granted to it by hand. See Homelab/docs/screenshots.md.
#
# SIGNING IS NOT OPTIONAL. A TCC grant is recorded against a code-signing
# requirement. For the linker's ad-hoc signature that requirement is the
# cdhash, which changes with every build -- so shipping a new shotd silently
# revoked Screen Recording on every Mac, and the next capture failed with
# "could not create image from window". Measured on gordon 2026-10-04.
#
# Signed with Developer ID instead, the requirement is the identifier plus the
# team OU and contains no hash, so the grant survives every future rebuild.
# Keep SHOTD_IDENTIFIER and the identity stable: changing either is what starts
# the re-granting over again.
SHOTD_IDENTIFIER="co.sstools.shotd"
SHOTD_IDENTITY="Developer ID Application: Brennan Stehling (XV8BAAVZ6V)"

if [ -f ".build/release/shotd" ]; then
    if ! codesign --force --options runtime \
            -i "$SHOTD_IDENTIFIER" -s "$SHOTD_IDENTITY" \
            ./.build/release/shotd; then
        echo "Error: could not sign shotd with '$SHOTD_IDENTITY'." >&2
        echo "       Installing it ad-hoc signed would revoke Screen Recording" >&2
        echo "       on every Mac, so shotd was NOT installed." >&2
        echo "       Check: security find-identity -v -p codesigning" >&2
        exit 1
    fi
    cp ./.build/release/shotd ~/bin/
    chmod +x ~/bin/shotd
    echo "✓ Successfully installed shotd to ~/bin/shotd"
    echo "  signed as $SHOTD_IDENTIFIER; designated requirement:"
    codesign -d --requirements - ~/bin/shotd 2>&1 | sed -n 's/^designated => /  /p'
    echo "  (agent only -- see Homelab/docs/screenshots.md to load and grant it)"
fi

echo "✓ Successfully installed windows to ~/bin/windows"
echo "✓ Run 'windows --help' to get started"
