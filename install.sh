#!/bin/zsh

set -e

# Build in release mode
echo "Building windows and promptwatch..."
swift build -c release

# Check if build succeeded
if [ ! -f ".build/release/windows" ] || [ ! -f ".build/release/promptwatch" ]; then
    echo "Error: Build failed or binary not found" >&2
    exit 1
fi

# Create bin directory if it doesn't exist
mkdir -p ~/bin

# Copy a binary under a temporary name, then move it into place. After writing
# over a signed executable that is running, macOS kills the next start of it.
# After a move, the running process keeps the old file and the next start uses
# the new one.
install_binary() {
    local name=$1 tmp
    tmp=$(mktemp ~/bin/.$name.XXXXXX)
    if ! { cp ./.build/release/$name "$tmp" && chmod 755 "$tmp" &&
            mv -f "$tmp" ~/bin/$name; }; then
        rm -f "$tmp"
        echo "Error: could not install $name to ~/bin/$name" >&2
        exit 1
    fi
}

install_binary windows
# It needs no permission, so the linker's ad-hoc signature will do. A copy that is
# running goes on until it is restarted.
install_binary promptwatch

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
# SHOTD_IDENTITY in the environment signs with another identity.
SHOTD_IDENTITY="${SHOTD_IDENTITY:-Developer ID Application: Brennan Stehling (XV8BAAVZ6V)}"

# "-" is the ad-hoc identity, which needs no certificate. The list includes
# identities that are not valid, such as expired ones: those are present, so
# they must fail below instead of being skipped.
has_shotd_identity() {
    [ "$SHOTD_IDENTITY" = "-" ] && return 0
    local identities
    if ! identities=$(security find-identity -p codesigning); then
        echo "Error: could not list the signing identities; shotd was NOT installed." >&2
        exit 1
    fi
    print -r -- "$identities" | grep -qiF -- "$SHOTD_IDENTITY"
}

if [ -f ".build/release/shotd" ] && ! has_shotd_identity; then
    echo "Skipped shotd: the signing identity '$SHOTD_IDENTITY'"
    echo "  is not in your keychain. Only the optional screenshot agent needs it."
    echo "  To install shotd too, name an identity of your own:"
    echo "    SHOTD_IDENTITY='<identity>' ./install.sh"
    echo "  This lists yours: security find-identity -v -p codesigning"
elif [ -f ".build/release/shotd" ]; then
    if ! codesign --force --options runtime \
            -i "$SHOTD_IDENTIFIER" -s "$SHOTD_IDENTITY" \
            ./.build/release/shotd; then
        echo "Error: could not sign shotd with '$SHOTD_IDENTITY'." >&2
        echo "       Installing it ad-hoc signed would revoke Screen Recording" >&2
        echo "       on every Mac, so shotd was NOT installed." >&2
        echo "       Check: security find-identity -v -p codesigning" >&2
        exit 1
    fi
    install_binary shotd
    echo "✓ Successfully installed shotd to ~/bin/shotd"
    echo "  signed as $SHOTD_IDENTIFIER; designated requirement:"
    codesign -d --requirements - ~/bin/shotd 2>&1 | sed -n 's/^designated => /  /p'
    echo "  (agent only -- see Homelab/docs/screenshots.md to load and grant it)"
    echo "  If the agent is already loaded, the old version runs until you restart it:"
    echo '    launchctl kickstart -k gui/$(id -u)/co.sstools.shotd'
fi

echo "✓ Successfully installed windows to ~/bin/windows"
echo "✓ Successfully installed promptwatch to ~/bin/promptwatch"
echo "✓ Run 'windows --help' or 'promptwatch --help' to get started"
