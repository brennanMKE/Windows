#!/bin/bash
# Whether a helper can press the buttons of prompts, for issue 0028. The
# research/pressing-* scenarios.
#
#   pressing.sh allow     the allowing button of each kind, by Accessibility and by a click
#   pressing.sh deny      the refusing one
#   pressing.sh gatekeeper  the buttons of its dialogs
#   pressing.sh changed   a prompt that is replaced before the press, and then a lock
#
# What counts is the answer that PromptLab gets. Each result is a line of results.jsonl.
# It fails only if a prompt did not come up as expected, or if the check let a press
# through that it must stop. No password is typed and no switch is changed.

# shellcheck source=scripts/guest/test-lib.sh
source "$(dirname "$0")/test-lib.sh"
results=$out/results.jsonl
: >"$results"
forget() {
    tccutil reset All co.sstools.PromptLab >/dev/null 2>&1
}
trap 'stop_all; forget' EXIT

open_now() { PromptProbe 2>/dev/null; }
none_is_open() { open_now | jq -e '.prompts == []' >/dev/null; }
is_open() { open_now | jq -e --arg kind "$1" '.prompts | length == 1 and .[0].confidence == "certain" and .[0].kind == $kind' >/dev/null; }
count=0
# PromptLab writes its log where it can be read while it waits.
ask() { # KIND AS_PROMPTPROBE_NAMES_IT. Sets $answers and $looked
    answers=$out/$((count += 1))-$1
    looked=$answers.look
    start /bin/bash -c 'exec scripts/guest/promptlab.sh "$0" >"$1"' "$1" "$answers.jsonl"
    asked=$started
    wait_for 15 is_open "$2" || fail "$1: no prompt, or another: $(open_now | cut -c1-400)"
    sleep 0.5
    prompt-press look >"$looked"
    jq -e 'length == 1' "$looked" >/dev/null || fail "$1 cannot be read: $(cat "$looked")"
}
ended() { ! kill -0 "$asked" 2>/dev/null; }
# promptlab.sh passes the log on when its app has ended.
answer() { # SECONDS
    wait_for "$1" ended
    jq -rs 'map(select(.event == "answered")) | last | if . then "\(.answer)\(if .detail then " (\(.detail))" else "" end)" else "none" end' "$answers.jsonl"
}
record() { # CASE HOW RESULT ANSWER
    jq -nc --arg case "$1" --arg how "$2" --arg pressed "$3" --arg answer "$4" '$ARGS.named' | tee -a "$results"
}
clear_up() {
    local tries=6
    until none_is_open; do
        if ((tries-- <= 0)); then
            end_prompts
            wait_for 10 none_is_open || fail "a prompt stays"
        fi
        prompt-ui dismiss 2>/dev/null
        sleep 0.7
    done
    stop "$asked"
    forget
}
try() { # HOW(press|click) KIND AS_PROMPTPROBE_NAMES_IT BUTTON
    local pressed gone=no got
    ask "$2" "$3"
    pressed=$(prompt-press "$1" "$looked" "$4")
    wait_for 4 none_is_open && gone=yes
    got=$(answer 3)
    record "$2: $4" "$1" "$(jq -c ". + {windowGone: \"$gone\"}" <<<"$pressed")" "$got"
    clear_up
}

case ${1-} in
allow)
    mark="pressing-$(uuidgen)"
    logger "$mark"
    # A grant is not told to the app, and only a new clone makes macOS forget it.
    try press local-network local-network Allow
    log show --last 2m --info --style compact --predicate \
        "(process == 'nehelper' AND eventMessage CONTAINS 'User responded with local network') OR
         (process == 'logger' AND eventMessage CONTAINS '$mark')" | sed "1,/$mark/d" >"$out/local-network.log"
    record "local-network: the log" press "$(grep -o 'User responded.*' "$out/local-network.log")" ""
    for how in press click; do
        try $how camera camera Allow
        try $how microphone microphone Allow
        try $how contacts contacts Allow
        try $how calendar calendar "Allow Full Access"
        try $how desktop folder Allow
        try $how apple-events automation Allow
        # These need a password, which is never typed. What does the button do without one?
        try $how keychain keychain Allow
        try $how admin-password password OK
    done
    ;;
deny)
    try press local-network local-network "Don't Allow"
    for how in press click; do
        for kind in camera microphone contacts calendar; do try $how $kind $kind "Don't Allow"; done
        try $how desktop folder "Don't Allow"
        try $how apple-events automation "Don't Allow"
        try $how accessibility accessibility Deny
        try $how keychain keychain Deny
        try $how admin-password password Cancel
    done
    ;;
gatekeeper)
    # What macOS took as the answer since MARK. FileMerge, which is the app of first-open,
    # can end by itself outside of Xcode, so that it runs or not proves little.
    response() { # MARK
        log show --last 2m --info --style compact --predicate \
            "(process == 'syspolicyd' AND eventMessage CONTAINS 'handle prompt response') OR
             (process == 'logger' AND eventMessage CONTAINS '$1')" | sed "1,/$1/d" |
            sed -n 's/.*handle prompt response=\([A-Za-z]*\).*/\1/p' | xargs
    }
    gatekeeper() { # HOW KIND BUTTON
        local pressed gone=no runs=no mark crashes
        mark="pressing-$(uuidgen)"
        logger "$mark"
        count=$((count + 1)) looked=$out/$count-gatekeeper.look
        start scripts/guest/gatekeeper.sh "$2"
        asked=$started
        wait_for 20 is_open gatekeeper || fail "$2: no dialog"
        sleep 0.5
        prompt-press look >"$looked"
        pressed=$(prompt-press "$1" "$looked" "$3")
        wait_for 4 none_is_open && gone=yes
        sleep 2
        # macOS holds the process until the answer, and then it runs or is ended.
        pgrep -f '/GatekeeperSample\.app/Contents/MacOS/' >/dev/null && runs=yes
        crashes=$(find ~/Library/Logs/DiagnosticReports -name 'FileMerge*' -newer "$looked" 2>/dev/null | wc -l | xargs)
        record "gatekeeper $2: $3" "$1" "$(jq -c ". + {windowGone: \"$gone\"}" <<<"$pressed")" \
            "macOS logged: $(response "$mark"); app runs: $runs; crash reports: $crashes"
        pkill -f '/GatekeeperSample\.app/Contents/MacOS/'
        clear_up
    }
    for how in press click; do
        gatekeeper $how first-open Open
        gatekeeper $how first-open Cancel
        gatekeeper $how blocked Done
        gatekeeper $how damaged Cancel
    done
    ;;
changed)
    point() { jq -r --arg title "$1" '.[0].buttons[] | select(.title == $title) | "\(.x) \(.y)"' "$looked"; }
    # The camera's prompt is refused, and the microphone's takes its place.
    replace() {
        prompt-ui dismiss
        wait_for 5 none_is_open || fail "the first prompt stays"
        answer 5 >/dev/null
    }
    ask camera camera
    first=$looked
    replace
    ask microphone microphone
    pressed=$(prompt-press press "$first" Allow)
    code=$?
    got=$(answer 3)
    record "another prompt, checked" press "$pressed" "$got"
    [[ $code == 3 && $got == none ]] || fail "the check let a press through"
    is_open microphone || fail "the other prompt has gone"
    clear_up

    # The same words again. Only the window tells that it is another prompt.
    ask camera camera
    first=$looked
    replace
    forget
    ask camera camera
    jq -e --slurpfile first "$first" '.[0].texts == $first[0][0].texts and .[0].window != $first[0][0].window' "$looked" >/dev/null ||
        fail "not the same words in another window"
    pressed=$(prompt-press press "$first" Allow)
    code=$?
    got=$(answer 3)
    record "the same words in another window, checked" press "$pressed" "$got"
    [[ $code == 3 && $got == none ]] || fail "the check let a press through"
    clear_up

    # Without a check: a button that was found in the first prompt.
    ask camera camera
    start /bin/bash -c 'prompt-press hold Allow "$0" >"$0.result"' "$out/go-replaced"
    wait_for 5 test -e "$out/go-replaced.ready" || fail "no button to hold"
    replace
    ask microphone microphone
    touch "$out/go-replaced"
    wait_for 10 test -s "$out/go-replaced.result" || fail "the held press does not end"
    record "another prompt, button found before" hold "$(cat "$out/go-replaced.result")" "$(answer 3)"
    clear_up

    # Without a check: the place where the first one had its button.
    ask camera camera
    read -r x y <<<"$(point Allow)"
    replace
    ask microphone microphone
    record "another prompt, place found before" click-at "$(prompt-press click-at "$x" "$y")" "$(answer 3)"
    clear_up

    # A button that was found before the lock, and its place. The lock stays, so it is last.
    ask camera camera
    start /bin/bash -c 'prompt-press hold Allow "$0" >"$0.result"' "$out/go-locked"
    wait_for 5 test -e "$out/go-locked.ready" || fail "no button to hold"
    read -r x y <<<"$(point Allow)"
    lock_screen
    sleep 1
    pressed=$(prompt-press press "$looked" Allow)
    code=$?
    got=$(answer 3)
    record "locked, checked" press "$pressed" "$got"
    [[ $code == 4 && $got == none ]] || fail "the check let a press through"
    record "locked, place found before" click-at "$(prompt-press click-at "$x" "$y")" "$(answer 3)"
    touch "$out/go-locked"
    wait_for 10 test -s "$out/go-locked.result" || fail "the held press does not end"
    record "locked, button found before" hold "$(cat "$out/go-locked.result")" "$(answer 5)"
    end_prompts
    ;;
*) exit 64 ;;
esac
say "$(wc -l <"$results" | xargs) results, $1"
