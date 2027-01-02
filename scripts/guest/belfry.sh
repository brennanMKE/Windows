#!/bin/bash
# What a client of Belfry is told about real prompts that promptwatch finds. The scenario
# joint/belfry, which needs `belfry` and `belfry-host`: scripts/verify.sh --with FOLDER.
#
# A throwaway server of Belfry runs in the user's session, started through LabHost. It
# starts promptwatch by itself. A second promptwatch writes its lines beside it, in
# $out/watch/events, to compare them if a snapshot is wrong.

# shellcheck source=scripts/guest/test-lib.sh
source "$(dirname "$0")/test-lib.sh"
belfry=$HOME/verify-bin/belfry
snapshots=$out/snapshots.jsonl
export BELFRY_CLIENT_HOME=$out/client
mkdir -p "$BELFRY_CLIENT_HOME" "$out/watch" && : >"$snapshots"
mark="belfry-$(uuidgen)"

forget() {
    local id
    for id in PromptLab LabHost; do tccutil reset All "co.sstools.$id"; done >/dev/null 2>&1
    # The terminal's prompt can be charged to a program without a bundle ID.
    tccutil reset SystemPolicyDesktopFolder >/dev/null 2>&1
}
trap 'pkill -x belfry; pkill -x belfry-host; pkill -x promptwatch; stop_all; forget' EXIT
forget

[[ -x $belfry && -x $belfry-host ]] || fail "belfry and belfry-host are not there: use --with"
{ sudo mkdir -p /usr/local/bin && sudo install -m 755 ~/verify-bin/promptwatch /usr/local/bin/promptwatch; } ||
    fail "could not install promptwatch"
logger "$mark"

# --- The server and its client ---

# shellcheck disable=SC2016  # the inner shell's
start open -n -W ~/verify-bin/LabHost.app --args /bin/bash -c \
    'tail -f /dev/null | "$0" test-server --json --exit-with-stdin >"$1/server.json" 2>"$1/server.err"' "$belfry" "$out"
wait_for 30 test -s "$out/server.json" || fail "no server: $(cat "$out/server.err")"
server() { jq -r ".$1" "$out/server.json"; }
socket=$(server socket)
"$belfry" hosts pair "127.0.0.1:$(server port)" --name joint --pin "$(server pairingCode)" --key-pin "$(server pin)" \
    >"$out/pair.log" 2>&1 || fail "not paired: $(cat "$out/pair.log")"
say "paired"

# It wants a person in a terminal. This is a server for this test only, in a VM.
cat >"$out/terminal.exp" <<'EXPECT'
set timeout 120
spawn -noecho {*}$argv
expect eof
exit [lindex [wait] 3]
EXPECT
in_terminal() { /usr/bin/expect -f "$out/terminal.exp" -- "$@"; }
in_terminal "$belfry" prompts on --socket "$socket" >"$out/on.log" 2>&1 || fail "not turned on: $(cat "$out/on.log")"
"$belfry" prompts --json --socket "$socket" | tee "$out/prompts.json" | jq -e .enabled >/dev/null ||
    fail "still off: $(cat "$out/prompts.json")"

set -m
"$belfry" data prompts --socket "$socket" >"$snapshots" 2>"$out/data.err" </dev/null &
jobs+=("$!")
set +m
start open -n -W ~/verify-bin/LabHost.app --args "$PWD/scripts/guest/start-watch.pl" "$out/watch" ~/verify-bin/promptwatch watch --json

# --- What it says ---

last() { tail -1 "$snapshots" | jq -ec ".data | $1"; }
expect() { # SECONDS JQ_CONDITION WHAT, of the newest snapshot
    wait_for "$1" last "$2" >/dev/null 2>&1 ||
        fail "not seen: $3. Snapshot: $(tail -1 "$snapshots" | cut -c1-600) $(cat "$out/data.err") promptwatch: $(tail -2 "$out/watch/events" | cut -c1-900)"
    say "$3: $(last '[.prompts[] | del(.id, .firstSeenAt)]')"
}
none_is_up() {
    ! windows --json | jq -e 'any(.[]; .bundleID | IN("com.apple.UserNotificationCenter", "com.apple.SecurityAgent",
        "com.apple.accessibility.universalAccessAuthWarn"))' >/dev/null
}
dismiss() {
    local tries=10
    until none_is_up; do
        ((tries-- > 0)) || fail "the prompts did not go away"
        prompt-ui dismiss
        sleep 0.7
    done
    expect 10 '.prompts == [] and .watcher == "running" and .complete != false' "gone"
}

expect 10 '.watcher == "running" and .prompts == [] and .complete != false' "it looks, and nothing is open"

start scripts/guest/promptlab.sh camera
expect 30 '.prompts | length == 1 and (.[0] | .kind == "camera" and .confidence == "certain"
    and .permission == "kTCCServiceCamera" and .origin == "otherApp" and .appName == "PromptLab")' "camera of another app"
dismiss

set -m
in_terminal "$belfry" attach --new --host joint -- /bin/ls "$HOME/Desktop" >"$out/attach.log" 2>&1 </dev/null &
jobs+=("$!")
set +m
expect 40 '.prompts | length == 1 and (.[0] | .kind == "folder" and .confidence == "certain" and .programName == "ls"
    and .origin == "thisServer" and .source == "terminal" and (.terminalID | type == "string"))' "a folder, from a terminal of the server"
"$belfry" data terminals --socket "$socket" --once >"$out/terminals.json" 2>&1
grep -q "$(last '.prompts[0].terminalID' | tr -d '"')" "$out/terminals.json" || fail "no terminal with that ID: $(cut -c1-500 "$out/terminals.json")"
say "the terminal is in the server's list"
dismiss

# These requests return at once. An app that runs on is found, and one that has ended is not.
start scripts/guest/promptlab.sh screen-recording stay
expect 30 '.prompts | length == 1 and (.[0] | .kind == "screen-recording" and .confidence == "certain"
    and .permission == "kTCCServiceScreenCapture" and .origin == "otherApp" and .appName == "PromptLab")' "screen recording"
dismiss
start scripts/guest/promptlab.sh input-monitoring
expect 30 '.prompts | length == 1 and (.[0] | .kind == "input-monitoring" and .confidence == "certain"
    and .permission == "kTCCServiceListenEvent" and .origin == "unknown" and .programName == "PromptLab")' "input monitoring, by a program that has ended"
dismiss

start scripts/guest/promptlab.sh keychain
expect 30 '.prompts | length == 1 and (.[0] | .kind == "keychain" and .confidence == "certain" and .origin == "unknown")' "keychain, whose app macOS does not tell"
# Two at once.
start scripts/guest/promptlab.sh local-network
expect 60 '.prompts | length == 2 and .[0].kind == "keychain" and (.[1] | .kind == "local-network"
    and .origin == "unknown" and .appName == "PromptLab")' "local network as well, with only a name"
dismiss

# The server's own programs asked for nothing. In the terminal it was `ls`.
log show --last boot --info --style compact --predicate \
    "(process == 'tccd' AND eventMessage BEGINSWITH 'AUTHREQ_ATTRIBUTION') OR
     (process == 'tccd' AND eventMessage BEGINSWITH 'AUTHREQ_PROMPTING') OR
     (process == 'logger' AND eventMessage CONTAINS '$mark')" | sed "1,/$mark/d" >"$out/requests.log"
prompting=$(grep -c AUTHREQ_PROMPTING "$out/requests.log")
[[ $prompting == 2 ]] || fail "$prompting privacy prompts instead of the camera and the folder"

vm-screen switch
expect 20 '.complete == false or .watcher != "running"' "another session in front"
last '.reason == "session-not-in-front"' >/dev/null || fail "the reason is missing: $(tail -1 "$snapshots")"
jq -r .event "$out/watch/events" | sort | uniq -c
result="camera, folder in a terminal, screen recording, input monitoring, keychain, local network and another session: all as agreed"
say "$result"
