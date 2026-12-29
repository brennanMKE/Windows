#!/bin/bash
# Open a quarantined app so that Gatekeeper shows a dialog, and wait until the
# dialog has its answer.
#
# Usage: scripts/guest/gatekeeper.sh first-open|blocked|damaged
#
#   first-open  "is an app downloaded from the Internet": a copy of FileMerge
#               from Xcode, because this needs an app that Gatekeeper accepts,
#               and nothing made here can be notarized
#   blocked     "Not Opened": an app made here and signed ad hoc, so its
#               developer is unknown
#   damaged     "is damaged and can't be opened": the same, changed after it was
#               signed
#
# The trigger of the gatekeeper-* scenarios. Each run opens a new copy in a
# folder of its own and deletes it at the end, so there is no answer to reset.
# Nothing here changes Gatekeeper's settings. Exits 0 if macOS ended the app
# because the dialog was refused, and 1 if no app was held back.

if [[ $(/usr/sbin/sysctl -n kern.hv_vmm_present) != 1 ]]; then
    echo "This raises a Gatekeeper dialog, so it runs only in a VM." >&2
    exit 2
fi
if [[ $(spctl --status) != "assessments enabled" ]]; then
    echo "Gatekeeper is turned off here, so there would be no dialog." >&2
    exit 2
fi
kind=${1:?which kind?}
work=$(mktemp -d) || exit 2
app=$work/GatekeeperSample.app

# macOS starts a quarantined app from a folder with a random name, and holds the
# process until the dialog is answered. So look for the end of its path.
running() { pgrep -f '/GatekeeperSample\.app/Contents/MacOS/' >/dev/null; }

finish() {
    pkill -f '/GatekeeperSample\.app/Contents/MacOS/'
    rm -rf "$work"
}
trap finish EXIT
trap 'exit 143' TERM

case $kind in
first-open)
    ditto "$(xcode-select -p)/../Applications/FileMerge.app" "$app" || exit 2
    ;;
blocked | damaged)
    mkdir -p "$app/Contents/MacOS"
    printf '#!/bin/sh\nexit 0\n' >"$app/Contents/MacOS/GatekeeperSample"
    chmod +x "$app/Contents/MacOS/GatekeeperSample"
    plutil -create xml1 "$app/Contents/Info.plist" &&
        plutil -insert CFBundleIdentifier -string co.sstools.GatekeeperSample "$app/Contents/Info.plist" &&
        plutil -insert CFBundleExecutable -string GatekeeperSample "$app/Contents/Info.plist" &&
        plutil -insert CFBundlePackageType -string APPL "$app/Contents/Info.plist" &&
        codesign --force --sign - "$app" || exit 2
    [[ $kind == damaged ]] && echo "# changed" >>"$app/Contents/MacOS/GatekeeperSample"
    ;;
*)
    echo "Unknown kind: $kind" >&2
    exit 64
    ;;
esac

# What a browser puts on a download: flags, time, its name, and an ID.
xattr -w com.apple.quarantine "0081;$(printf %x "$(date +%s)");Safari;$(uuidgen)" "$app" || exit 2
open "$app" || exit 2

tries=50
until running; do
    ((tries-- > 0)) || { echo "The app did not start, so nothing was held back" >&2; exit 1; }
    sleep 0.2
done
echo "$kind: started and held by macOS"
while running; do sleep 0.2; done
echo "$kind: ended"
