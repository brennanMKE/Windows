#!/bin/bash
# What a picture of the screen shows, for issue 0039 and the experiments of Batty's plan
# (docs/design/server-screenshots.md there). The research/picturing-* scenarios.
#
#   picturing.sh who           E2: which programs may take one
#   picturing.sh unlocked      E3: each kind of prompt on a clear screen
#   picturing.sh locked        E4: prompts from before a lock that stays, and behind it
#   picturing.sh unlock        E4: prompts with the display off, and then the unlock
#   picturing.sh states        E5: display off, screen saver, login window in front
#   picturing.sh idle          E5: what keeps an idle screen on
#   picturing.sh cost          E7: time, processor and memory
#   picturing.sh formats       E8: sizes, and whether small text can be read
#
# Each result is a line of results.jsonl, and the pictures are beside it. It fails only if
# the screen was not in the state that a question needs. What a picture shows is the
# result, and not a reason to fail. Look at the pictures too: a number can miss something.
#
# `take` is the only place that knows the tool. It is a stand-in until Belfry's helper is
# there.

# shellcheck source=scripts/guest/test-lib.sh
source "$(dirname "$0")/test-lib.sh"
part=${1-}
results=$out/results.jsonl
: >"$results"
forget() {
    local id
    for id in PromptLab LabHost; do tccutil reset All "co.sstools.$id"; done >/dev/null 2>&1
}
trap 'stop_all; end_prompts; forget' EXIT

record() { # CASE JSON
    jq -nc --arg case "$1" --argjson result "${2:-null}" '{case: $case} + ($result // {error: "nothing was printed"})' |
        tee -a "$results" | cut -c1-900
}
# The whole display into FILE, to fit WIDTH x HEIGHT. Prints one JSON object.
take() { screen-picture display "${2:-4096}" "${3:-4096}" "$1"; }
# What can be read in it, on one line.
text_of() { screen-picture read "$@" | jq -c '{text: ((.lines // []) | join(" | ") | .[:400])}'; }
with_text() { # JSON PNG
    if [[ -e $2 ]]; then jq -c --argjson text "$(text_of "$2")" '. + $text' <<<"$1"; else echo "$1"; fi
}
picture() { # CASE FILE_NAME
    record "$1" "$(with_text "$(take "$out/$2.png")" "$out/$2.png")"
}

open_now() { PromptProbe 2>/dev/null; }
none_is_open() { open_now | jq -e '.prompts == []' >/dev/null; }
is_open() { open_now | jq -e --argjson count "$1" '(.prompts | length) == $count and .prompts[-1].confidence == "certain"' >/dev/null; }
raise() { # KIND [HOW_MANY_ARE_OPEN_THEN]. Sets $window
    case $1 in
    gatekeeper-*) start scripts/guest/gatekeeper.sh "${1#gatekeeper-}" ;;
    folder-by-ls) start open -n -W ~/verify-bin/LabHost.app --args /bin/ls "$HOME/Desktop" ;;
    *) start scripts/guest/promptlab.sh "$1" ;;
    esac
    wait_for 40 is_open "${2:-1}" || fail "$1: no prompt, or another: $(open_now | cut -c1-500)"
    sleep 0.5 # let it finish appearing
}
window_of() { open_now | jq "[.prompts[] | select(.kind == \"$1\")][0].windowID"; } # KIND_AS_PROMPTPROBE_NAMES_IT
frame_of() { windows --json | jq -c "[.[] | select(.windowID == $1)][0] | {points: \"\(.bounds.width)x\(.bounds.height)\"}"; }
clear_up() {
    local tries=6
    until none_is_open; do
        if ((tries-- <= 0)) || is_locked; then
            end_prompts
            wait_for 15 none_is_open || fail "a prompt stays: $(open_now | cut -c1-300)"
            break
        fi
        prompt-ui dismiss 2>/dev/null
        sleep 0.7
    done
    stop "$started"
    forget
}
window_picture() { # CASE FILE_NAME WINDOW_ID
    local taken frame
    taken=$(screen-picture window "$3" "$out/$2.png")
    frame=$(frame_of "$3")
    record "$1" "$(with_text "$(jq -c --argjson frame "$frame" '. + {window: $frame}' <<<"$taken")" "$out/$2.png")"
}

case $part in
who)
    # The guest agent has the permission, and the tool has none of its own.
    record "child of the program that has it" "$(screen-picture list)"
    picture "child of the program that has it" child
    record "grandchild, through two shells" \
        "$(/bin/zsh -f -c "/bin/bash -c 'screen-picture display 4096 4096 \"$out/grandchild.png\"; exit \$?'; exit \$?")"
    # The same tool, started by others that do not have it. What macOS says is the result,
    # and so is a prompt, which nobody answers.
    elsewhere() { # CASE NAME
        wait_for 40 test -s "$out/$2.json"
        record "$1" "$(head -1 "$out/$2.json" 2>/dev/null)"
        sleep 3
        record "$1: what is open then" "$(open_now | jq -c '{prompts: [.prompts[] | {kind, confidence, permission, program}]}')"
        prompt-ui read | jq -c '[.[].texts]' | tee "$out/$2-prompt.json"
        end_prompts
        sleep 2
    }
    # shellcheck disable=SC2016  # the inner shell's
    start open -n -W ~/verify-bin/LabHost.app --args /bin/bash -c \
        '"$0" display 4096 4096 "$1.png" >"$1.json"' "$HOME/verify-bin/screen-picture" "$out/lab-host"
    elsewhere "child of an app that does not have it" lab-host
    label=co.sstools.test-picture
    # shellcheck disable=SC2016
    launchctl submit -l "$label" -- /bin/bash -c \
        '[[ -e $1.json ]] || "$0" display 4096 4096 "$1.png" >"$1.json"; sleep 600' "$HOME/verify-bin/screen-picture" "$out/launchd"
    elsewhere "started by launchd" launchd
    launchctl remove "$label"
    jq -se '.[1].error == null and .[1].width > 0' "$results" >/dev/null || fail "no picture even with the permission"
    ;;

unlocked)
    take "$out/clear.png" >/dev/null
    screen=$(screen-picture list | jq -r '.shareable[0].points')
    # Reduced too, to the height that a narrow Pane has.
    for kind in local-network camera microphone contacts calendar desktop apple-events accessibility \
        keychain admin-password folder-by-ls gatekeeper-first-open gatekeeper-blocked gatekeeper-damaged; do
        raise "$kind"
        window=$(open_now | jq '.prompts[0].windowID')
        prompt-ui read >"$out/$kind.prompt.json"
        place=$(windows --json | jq -r --arg screen "$screen" --argjson window "$window" '
            ($screen | split("x") | map(tonumber)) as [$width, $height]
            | [.[] | select(.windowID == $window)][0].bounds
            | "\(.x / $width) \(.y / $height) \(.width / $width) \(.height / $height)"')
        for size in "4096 4096 full" "640 480 small"; do
            read -r width height name <<<"$size"
            file=$out/$kind-$name.png
            taken=$(take "$file" "$width" "$height")
            # shellcheck disable=SC2086  # four numbers
            seen=$(screen-picture read "$file" $place)
            record "$kind, $name" "$(jq -nc --argjson taken "$taken" --argjson seen "$seen" --slurpfile prompt "$out/$kind.prompt.json" '
                # Without braces: inside of "$()" this bash takes {3,} for its own.
                def words: [scan("[A-Za-z][A-Za-z][A-Za-z]+") | ascii_downcase] | unique;
                ([$prompt[0][] | .texts[], .buttons[]] | join(" ") | words) as $want
                | (($seen.lines // []) | join(" ") | words) as $got
                | $taken + {wordsInPrompt: ($want | length), wordsRead: ($want - ($want - $got) | length), missing: ($want - $got)}')"
        done
        jq -se '.[-1].wordsInPrompt > 0' "$results" >/dev/null || fail "$kind: its own words are not known"
        window_picture "$kind, its window" "$kind-window" "$window"
        clear_up
    done
    ;;

locked)
    raise camera 1
    raise keychain 2
    raise admin-password 3
    raise accessibility 4
    picture "before the lock" before
    # Behind a lock the display goes off within a minute, and no assertion stopped that. Then
    # there is nothing to take, so it is turned on again before each prompt. The lock stays.
    is_lit() { ! has_shield; }
    light_up() {
        local tries=6
        # Once was not always enough.
        until caffeinate -u -t 2 && wait_for 3 is_lit; do
            ((tries-- > 0)) || fail "the display stays off"
            sleep 2
        done
        is_locked || fail "the screen is not locked any more"
    }
    before=$(open_now | jq -c '.prompts | map({kind, windowID})')
    lock_screen
    sleep 2
    record "the displays, locked" "$(screen-picture list)"
    picture "the display, locked with a password" locked
    for kind in camera keychain password accessibility; do
        window_picture "$kind from before the lock, its window" "before-$kind" \
            "$(jq ".[] | select(.kind == \"$kind\").windowID" <<<"$before")"
    done
    stop_all
    clear_up
    light_up
    raise camera
    # As shotd takes it.
    screencapture -x -o -l "$(open_now | jq '.prompts[0].windowID')" "$out/screencapture.png" 2>"$out/screencapture.log"
    record "the same by screencapture" "{\"made\": $([[ -s $out/screencapture.png ]] && echo true || echo false), \"displayOff\": $(has_shield && echo true || echo false)}"
    picture "the display, with a prompt raised behind the lock" behind
    clear_up
    for kind in apple-events accessibility keychain admin-password gatekeeper-blocked \
        local-network camera microphone contacts calendar desktop; do
        light_up
        raise "$kind"
        window=$(open_now | jq '.prompts[0].windowID')
        # The display can go off in between. Then the same window is tried again.
        for attempt in 1 2 3 4; do
            window_picture "$kind raised behind the lock, its window, attempt $attempt" "behind-$kind" "$window"
            jq -se '.[-1].error == null' "$results" >/dev/null && break
            has_shield || break
            ((attempt < 4)) || fail "$kind: the display does not stay on"
            light_up
        done
        clear_up
    done
    ;;

unlock)
    # The image asks for no password when the display comes back on.
    for kind in camera keychain; do
        raise "$kind"
        window=$(open_now | jq '.prompts[0].windowID')
        display_off
        window_picture "$kind from before, with the display off, its window" "$kind-before-off" "$window"
        display_on
        clear_up
    done
    for kind in camera desktop keychain admin-password accessibility; do
        display_off
        raise "$kind"
        window=$(open_now | jq '.prompts[0].windowID')
        window_picture "$kind, raised with the display off" "$kind-off" "$window"
        display_on
        for after in 1 3 8; do
            sleep $((after == 1 ? 1 : after == 3 ? 2 : 5))
            record "$kind, $after s after the unlock" "$(frame_of "$window")"
        done
        window_picture "$kind, its window after the unlock" "$kind-on" "$window"
        picture "$kind, the display after the unlock" "$kind-display"
        clear_up
    done
    ;;

states)
    state() { # CASE FILE_NAME
        record "$1: the displays" "$(screen-picture list)"
        picture "$1" "$2"
    }
    state "display on" on
    raise camera
    display_off
    sleep 2
    state "display off" off
    has_shield || fail "the picture turned the display on"
    is_locked || fail "the picture unlocked the screen"
    say "the display stays off"
    display_on
    clear_up
    open -a ScreenSaverEngine
    saver_runs() { pgrep -x ScreenSaverEngine >/dev/null || windows --json | jq -e 'any(.[]; .bundleID | test("ScreenSaver"; "i"))' >/dev/null; }
    wait_for 10 saver_runs || fail "no screen saver"
    sleep 5
    is_locked && locked=yes || locked=no
    state "screen saver, locked: $locked" saver
    pkill -x ScreenSaverEngine
    # It can leave the screen locked, which only waking the display ends here.
    display_off
    display_on
    raise admin-password
    vm-screen switch
    sleep 5
    state "login window in front" login
    window_picture "a password prompt behind the login window, its window" login-password "$(window_of password)"
    ;;

idle)
    # Nobody touches the VM, so only time passes. The display goes off after a minute.
    pmset -g custom >"$out/pmset-before.txt"
    sudo pmset -a displaysleep 1 || fail "pmset"
    idle() { # CASE FILE_NAME SECONDS. Starts from a display that is on, and says when it went off
        local began=$SECONDS
        caffeinate -u -t 1
        wait_for 10 is_unlocked || fail "$1: still locked"
        pmset -g assertions >"$out/$2-assertions.txt"
        until has_shield; do
            ((SECONDS - began < $3)) || break
            sleep 1
        done
        if has_shield; then
            sleep 1
            record "$1" "{\"wentOffAfter\": $((SECONDS - began)), \"locked\": $(is_locked && echo true || echo false)}"
        else
            record "$1" "{\"stillOnAfter\": $((SECONDS - began)), \"locked\": $(is_locked && echo true || echo false)}"
        fi
        pmset -g assertions >"$out/$2-assertions-after.txt"
    }
    idle "nothing" nothing 240
    jq -e 'select(.case == "nothing").wentOffAfter' "$results" >/dev/null || fail "the display does not go off by itself, so the rest says nothing"
    start caffeinate -d
    assertion=$started
    idle "a power assertion for the display (caffeinate -d)" assertion 240
    stop "$assertion"
    start screen-picture series 50 5 1600 1000
    series=$started
    idle "one picture every 5 seconds" series 240
    stop "$series"
    idle "nothing, once more" nothing-again 240
    ;;

cost)
    record "before" "{\"load\": \"$(sysctl -n vm.loadavg)\", \"processors\": $(sysctl -n hw.ncpu)}"
    take "$out/warm.png" >/dev/null
    for box in "1600 1000" "3200 2000"; do
        read -r width height <<<"$box"
        for run in 1 2 3; do
            # shellcheck disable=SC2086
            record "one picture, $width x $height, run $run" "$(screen-picture series 1 0 $box)"
        done
        # shellcheck disable=SC2086
        record "one every 5 seconds, $width x $height" "$(screen-picture series 12 5 $box)"
    done
    ;;

formats)
    # The VM's screen has one pixel for each point. Text of 22 and 26 is what 11 and 13
    # points are on a Retina display.
    record "the displays" "$(screen-picture list)"
    share() { # PNG WORDS. How much of the made-up words can be read, in percent, by size of text
        screen-picture words "$1" | jq -c --slurpfile sample "$2" '
            ([.lines[]? | ascii_downcase | scan("[a-z]+")] | unique) as $got
            | {read: ($sample[0].words | map_values(. as $want | (($want | unique) - $got | length) as $missing
                | 100 * (1 - $missing / ($want | length)) | round))}'
    }
    for content in "full of text:1" "a window over the desktop:0.6"; do
        words=$out/words-${content##*:}.json
        start screen-picture sample "$words" "${content##*:}"
        wait_for 20 test -s "$words" || fail "no sample"
        sleep 2
        for box in "1600 1000" "3200 2000"; do
            read -r width height <<<"$box"
            png=$out/$width-${content##*:}.png
            # shellcheck disable=SC2086
            take "$png" $box >"$png.json"
            shared=$(share "$png" "$words")
            record "${content%:*}, $width x $height, not compressed" "$(jq -c --argjson share "$shared" '. + $share' "$png.json")"
            for format in jpeg heic; do
                for quality in 0.4 0.6 0.8 max:150000 max:300000; do
                    file=${png%.png}-${quality/:/-}.$format
                    made=$(screen-picture encode "$png" "$format" "$quality" "$file")
                    shared=$(share "$file" "$words")
                    record "${content%:*}, $width x $height, $format $quality" "$(jq -c --argjson share "$shared" '. + $share' <<<"$made")"
                done
            done
        done
        stop "$started"
        sleep 1
    done
    ;;
*) exit 64 ;;
esac
say "$(wc -l <"$results" | xargs) results, $part"
