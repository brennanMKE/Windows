#!/bin/bash
# The guest's half of scripts/record-samples.sh. Never run it directly on a Mac.
#
#   record.sh reminder DIR   the reminder about screen recording; before
#                            `scenario.sh prepare first`, which answers it
#   record.sh unlocked DIR   every prompt, and the controls
#   record.sh locked DIR     locks the screen. The clone is of no use afterwards.
#
# DIR gets one folder for each sample. record-samples.sh describes the files.

set -uo pipefail
if [[ $(/usr/sbin/sysctl -n kern.hv_vmm_present) != 1 ]]; then
    echo "This raises prompts and locks the screen, so it runs only in a VM." >&2
    exit 2
fi
cd "$(dirname "$0")/../.." || exit 2
PATH=$HOME/verify-bin:$PATH
[[ ${2-} == /* ]] || { sed -n '2,/^$/s/^# \{0,1\}//p' "$0" >&2; exit 64; }
root=$2 screen=unlocked
raw=$(mktemp -d) || exit 2

fail() {
    echo "FAILED: $*" >&2
    windows --json | jq -c '.[] | [.bundleID, .title, .layer]' >&2
    tail -5 "$raw/triggers.log" >&2
    exit 1
}

wait_for() { # SECONDS COMMAND...
    local tries=$(($1 * 5))
    shift
    until "$@"; do
        ((tries-- > 0)) || return 1
        sleep 0.2
    done
}

# --- What is on the screen ---

# Count the prompts' windows. Gatekeeper's progress window has layer 3.
owners='["com.apple.UserNotificationCenter", "com.apple.SecurityAgent",
    "com.apple.coreservices.uiagent", "com.apple.accessibility.universalAccessAuthWarn"]'
prompts_up() { # NUMBER
    windows --json | jq -e --argjson owners "$owners" --argjson number "$1" \
        'map(select(.layer != 3 and (.bundleID | IN($owners[])))) | length == $number' >/dev/null
}
shows() { # JQ_CONDITION, about one window
    windows --json | jq -e "any(.[]; $1)" >/dev/null
}
is_locked() { [[ $(ioreg -n Root -d1 -a) == *CGSSessionScreenIsLocked* ]]; }

# --- One sample ---
#
# begin NAME, the action, windows_now FILE, end_begins, the answer, finish ...

begin() {
    sample=$root/$screen/$1 mark="sample-$(uuidgen)"
    echo "$screen/$1" >&2
    mkdir -p "$sample"
    logger "$mark-raised"
}
windows_now() {
    windows --json >"$raw/windows.json" || fail "no window list"
    scripts/guest/sanitize-sample.pl windows <"$raw/windows.json" >"$sample/$1" ||
        fail "could not save the windows"
}
end_begins() { logger "$mark-ended"; }

# The lines that say something about prompts, and lines like them that do not.
save_log() {
    log show --last boot --info --debug --style compact --predicate "
        (process == 'tccd' AND (eventMessage BEGINSWITH 'AUTHREQ_PROMPTING' OR
            eventMessage BEGINSWITH 'AUTHREQ_ATTRIBUTION' OR
            (eventMessage BEGINSWITH 'AUTHREQ_CTX' AND eventMessage CONTAINS 'preflight=no') OR
            eventMessage BEGINSWITH 'AUTHREQ_RESULT' OR
            eventMessage BEGINSWITH 'Prompting for access to indirect object' OR
            eventMessage BEGINSWITH 'AttributionChain:' OR
            eventMessage BEGINSWITH 'Delaying prompt for' OR
            eventMessage BEGINSWITH 'Handling access request to kTCCServiceAccessibility' OR
            eventMessage ENDSWITH 'does not allow prompting; returning Unknown' OR
            (eventMessage BEGINSWITH 'RE' AND eventMessage CONTAINS 'function=TCCAccessRequestIndirect,'))) OR
        (process == 'securityd' AND (eventMessage BEGINSWITH 'displaying keychain prompt' OR
            eventMessage CONTAINS 'user did not approve')) OR
        (process == 'authd' AND (eventMessage CONTAINS ' evaluates ' OR
            eventMessage CONTAINS 'running mechanism' OR eventMessage CONTAINS 'authorizing right' OR
            eventMessage CONTAINS 'authorize right' OR eventMessage CONTAINS 'granting right' OR
            eventMessage CONTAINS 'interaction not allowed' OR eventMessage BEGINSWITH 'Evaluate ')) OR
        (process == 'SecurityAgent' AND eventMessage CONTAINS 'AgentMechanism invoked') OR
        (process == 'nehelper' AND eventMessage CONTAINS[c] 'local network' AND
            NOT eventMessage CONTAINS 'icon configuration') OR
        (process == 'mDNSResponder' AND eventMessage CONTAINS[c] 'local network') OR
        (process == 'syspolicyd' AND (eventMessage BEGINSWITH 'present prompt' OR
            eventMessage BEGINSWITH 'Prompt shown' OR eventMessage BEGINSWITH 'handle prompt response' OR
            eventMessage BEGINSWITH 'GK eval ' OR
            eventMessage BEGINSWITH 'Terminating process due to Gatekeeper')) OR
        (process == 'CoreServicesUIAgent' AND (eventMessage == 'present code-evaluation prompt' OR
            eventMessage BEGINSWITH 'LAUNCH: Successful')) OR
        (process == 'replayd' AND eventMessage CONTAINS 'SCAlert showAlert') OR
        (subsystem == 'com.apple.xpc' AND
            eventMessage ENDSWITH 'peer=false name=com.apple.universalaccessAuthWarn') OR
        (process == 'logger' AND eventMessage BEGINSWITH '$mark')" >"$raw/all.txt" 2>&1
    # Every program that the scripts start, and every call of `windows`, makes tccd
    # check something. Keep those checks only if they are about the test app, or
    # if tccd asked. One sample keeps them all.
    if [[ $sample == */control-privacy-answered-silently ]]; then
        cp "$raw/all.txt" "$raw/log.txt"
    else
        perl -e '
            my @lines = <>;
            for (@lines) {
                $keep{$1} = 1 if /AUTHREQ_PROMPTING: msgID=([\d.]+),/
                    || /AUTHREQ_ATTRIBUTION: msgID=([\d.]+),.*(?:PromptLab|GatekeeperSample|LabHost)/;
            }
            for (@lines) {
                next if /AUTHREQ_(?:CTX|ATTRIBUTION|RESULT): msgID=([\d.]+),/ && !$keep{$1};
                next if /Handling access request to|AttributionChain:/ && !/PromptLab|LabHost/;
                print;
            }' "$raw/all.txt" >"$raw/log.txt"
    fi
    sed -n "/$mark-raised/,/$mark-ended/p" "$raw/log.txt" | grep -v "$mark" >"$raw/raised.log"
    sed -n "/$mark-ended/,\$p" "$raw/log.txt" | grep -v "$mark" >"$raw/ended.log"
    local part
    for part in raised ended; do
        scripts/guest/sanitize-sample.pl log <"$raw/$part.log" >"$sample/$part.log" ||
            fail "could not save the log"
    done
}

# finish ENDED_BY PROMPTS [PROMPTS_AFTER]: PROMPTS is "KIND PROGRAM [ACCESSING], ..."
# in the order in which they came up. ACCESSING is the program that made the request,
# if that is another one than the prompt names.
finish() {
    sleep 1
    [[ -e $sample/windows-after.json ]] || windows_now windows-after.json
    # The log can lag behind.
    sleep 1
    save_log
    local sip=false
    [[ $(csrutil status) == *"status: enabled."* ]] && sip=true
    jq -nS --arg screen "$screen" --argjson sip $sip --arg ended "$1" --arg up "$2" --arg after "${3-}" \
        --arg version "$(sw_vers -productVersion)" --arg build "$(sw_vers -buildVersion)" '
        def list: split(", ") | map(split(" ") | {kind: .[0], program: .[1], accessing: (.[2] // .[1])});
        {macOS: $version, build: $build, screen: $screen, sip: $sip, endedBy: $ended,
         prompts: ($up | list), promptsAfter: ($after | list)}' >"$sample/sample.json"
}

# --- Triggers ---

jobs=()
start() { # its own process group, so that all of it can be ended
    set -m
    "$@" >>"$raw/triggers.log" 2>&1 </dev/null &
    jobs+=($!)
    set +m
}
stop_triggers() {
    local job
    for job in ${jobs[@]+"${jobs[@]}"}; do
        kill -- "-$job" 2>/dev/null
        wait "$job" 2>/dev/null
    done
    jobs=()
}

forget() {
    tccutil reset All co.sstools.PromptLab >/dev/null || fail "tccutil"
    tccutil reset All co.sstools.LabHost >/dev/null || fail "tccutil"
    tccutil reset SystemPolicyDesktopFolder >/dev/null || fail "tccutil"
}

refuse() {
    prompt-ui dismiss || fail "could not refuse"
    wait_for 10 prompts_up 0 || fail "the prompt did not go away"
}

# Also those that come up when others are gone.
refuse_all() {
    local tries=10
    until prompt-ui dismiss && sleep 2 && prompts_up 0; do
        ((tries-- > 0)) || fail "the prompts did not go away"
    done
}

# Refuse the prompt. That needs Accessibility, which shows nothing of a prompt
# while the screen is locked. Then the only way is to end the programs that draw
# prompts. macOS starts them again when it needs them.
end_prompts() {
    if [[ $screen == unlocked ]]; then
        refuse
    else
        local name
        for name in UserNotificationCenter SecurityAgent CoreServicesUIAgent universalAccessAuthWarn; do
            pkill -9 -x "$name"
        done
        wait_for 10 prompts_up 0 || fail "the prompts did not go away"
    fi
}

# A prompt from start to end.
sample_prompt() { # NAME "KIND PROGRAM" COMMAND...
    local name=$1 what=$2
    shift 2
    prompts_up 0 || fail "the screen was not clear"
    [[ $screen == unlocked ]] || is_locked || fail "the screen is not locked"
    begin "$name"
    start "$@"
    wait_for 45 prompts_up 1 || fail "no prompt"
    sleep 1.5 # let it finish appearing
    prompts_up 1 || fail "the prompt did not stay"
    windows_now windows.json
    end_begins
    end_prompts
    finish "$([[ $screen == unlocked ]] && echo refused || echo killed)" "$what"
    stop_triggers
    forget
}

sample_all_prompts() {
    # First, because it works once for each clone.
    sample_prompt local-network "local-network PromptLab" scripts/guest/promptlab.sh local-network
    sample_prompt documents "folder PromptLab" scripts/guest/promptlab.sh documents
    sample_prompt desktop "folder PromptLab" scripts/guest/promptlab.sh desktop
    # Here another program than the one that is asked about opens the folder.
    sample_prompt desktop-by-ls "folder tart-guest-agent ls" ls "$HOME/Desktop"
    sample_prompt contacts "contacts PromptLab" scripts/guest/promptlab.sh contacts
    sample_prompt calendar "calendar PromptLab" scripts/guest/promptlab.sh calendar
    sample_prompt camera "camera PromptLab" scripts/guest/promptlab.sh camera
    sample_prompt microphone "microphone PromptLab" scripts/guest/promptlab.sh microphone
    sample_prompt apple-events "automation PromptLab" scripts/guest/promptlab.sh apple-events
    sample_prompt accessibility "accessibility PromptLab" scripts/guest/promptlab.sh accessibility
    sample_prompt screen-recording "screen-recording PromptLab" scripts/guest/promptlab.sh screen-recording
    sample_prompt input-monitoring "input-monitoring PromptLab" scripts/guest/promptlab.sh input-monitoring
    sample_prompt keychain "keychain PromptLab" scripts/guest/promptlab.sh keychain
    sample_prompt admin-password "password PromptLab" scripts/guest/promptlab.sh admin-password
    sample_prompt gatekeeper-first-open "gatekeeper GatekeeperSample" scripts/guest/gatekeeper.sh first-open
    sample_prompt gatekeeper-blocked "gatekeeper GatekeeperSample" scripts/guest/gatekeeper.sh blocked
    sample_prompt gatekeeper-damaged "gatekeeper GatekeeperSample" scripts/guest/gatekeeper.sh damaged

    # Requests of a command that another app started, as in a terminal.
    sample_prompt desktop-by-tool "folder LabHost ls" \
        open -n -W ~/verify-bin/LabHost.app --args /bin/ls "$HOME/Desktop"
    local kind
    for kind in contacts calendar camera; do
        sample_prompt "$kind-by-tool" "$kind LabHost lab-tool" scripts/guest/promptlab.sh "$kind" by-tool
    done
    sample_prompt apple-events-by-tool "automation LabHost lab-tool" scripts/guest/promptlab.sh apple-events by-tool
    sample_prompt accessibility-by-tool "accessibility LabHost lab-tool" scripts/guest/promptlab.sh accessibility by-tool
    sample_prompt screen-recording-by-tool "screen-recording LabHost lab-tool" scripts/guest/promptlab.sh screen-recording by-tool
    sample_prompt input-monitoring-by-tool "input-monitoring LabHost lab-tool" scripts/guest/promptlab.sh input-monitoring by-tool
    # These name the command itself.
    sample_prompt keychain-by-tool "keychain lab-tool" scripts/guest/promptlab.sh keychain by-tool
    sample_prompt admin-password-by-tool "password lab-tool" scripts/guest/promptlab.sh admin-password by-tool
}

# --- No prompt, or not only one ---

sample_no_prompt() { # NAME, after `begin` and the action
    prompts_up 0 || fail "there is a prompt"
    [[ -e $sample/windows.json ]] || windows_now windows.json
    end_begins
    finish "" ""
    stop_triggers
}

sample_controls() {
    begin control-desktop
    sample_no_prompt

    begin control-notification-banner
    # The first one in a clone shows nothing.
    local tries=10
    until wait_for 3 shows '.bundleID == "com.apple.notificationcenterui" and .layer == 21'; do
        ((tries-- > 0)) || fail "no banner"
        osascript -e 'display notification "Sample text" with title "Sample title"'
    done
    sample_no_prompt
    sleep 6 # until it is gone

    begin control-app-alert
    start osascript -e 'display alert "Sample alert" message "Sample text" giving up after 30'
    wait_for 20 shows '.appName == "osascript"' || fail "no alert"
    windows_now windows.json
    stop_triggers
    sample_no_prompt

    begin control-system-alert
    start vm-screen alert
    wait_for 20 prompts_up 1 || fail "no alert"
    sleep 1
    windows_now windows.json
    end_begins
    stop_triggers
    pkill -9 -x UserNotificationCenter
    wait_for 10 prompts_up 0 || fail "the alert did not go away"
    finish killed ""
}

# Requests like those of a prompt, that macOS answers by itself.
sample_near_misses() {
    # The refusal of a first request answers the second.
    start scripts/guest/promptlab.sh camera
    wait_for 20 prompts_up 1 || fail "no first request"
    sleep 1
    refuse
    sleep 1
    stop_triggers
    begin control-privacy-answered-silently
    scripts/guest/promptlab.sh camera >/dev/null 2>&1 || fail "no second request"
    prompt-ui read >/dev/null # checks a permission that it has
    sample_no_prompt
    forget

    # The right of the administrator prompt: root has it, and a request that does
    # not allow a prompt is refused.
    begin control-administrator-answered-silently
    sudo -n security authorize system.privilege.admin || fail "root does not have the right"
    security authorize system.privilege.admin && fail "the right was granted"
    sample_no_prompt

    # SecurityAgent stays for a while after a prompt.
    start scripts/guest/promptlab.sh keychain
    wait_for 20 prompts_up 1 || fail "no keychain prompt"
    sleep 1
    refuse
    sleep 1
    begin control-security-agent-without-window
    pgrep -xq SecurityAgent || fail "SecurityAgent is not running"
    sample_no_prompt

    # Gatekeeper's program shows its progress first if the app is large, but not
    # every time.
    local tries=12
    while true; do
        ((tries-- > 0)) || fail "no progress window"
        begin control-gatekeeper-verifying
        start scripts/guest/gatekeeper.sh blocked-large
        wait_for 120 shows '.bundleID == "com.apple.coreservices.uiagent"' || fail "no window"
        # The window grows to its size first.
        sleep 1.5
        prompts_up 1 || break
        refuse
        stop_triggers
    done
    windows_now windows.json
    end_begins
    wait_for 60 prompts_up 1 || fail "no prompt after it"
    sleep 1.5
    windows_now windows-after.json
    finish "" "" "gatekeeper GatekeeperSample"
    refuse
    stop_triggers
}

# The second request waits for the answer to the first.
sample_two() {
    begin two-at-once
    start scripts/guest/promptlab.sh camera
    wait_for 20 prompts_up 1 || fail "no prompt"
    start scripts/guest/promptlab.sh microphone
    sleep 5
    prompts_up 1 || fail "both are on the screen"
    windows_now windows.json
    end_begins
    prompt-ui dismiss
    sleep 3
    prompts_up 1 || fail "the second did not follow"
    windows_now windows-after.json
    finish refused "camera PromptLab" "microphone PromptLab"
    refuse
    stop_triggers
    forget
}

# Automation does not wait for the other privacy prompts.
sample_two_on_the_screen() {
    begin two-on-the-screen
    start scripts/guest/promptlab.sh camera
    wait_for 20 prompts_up 1 || fail "no prompt"
    start scripts/guest/promptlab.sh apple-events
    wait_for 20 prompts_up 2 || fail "no second prompt"
    # It has to wait, behind the camera.
    start scripts/guest/promptlab.sh microphone
    sleep 5
    prompts_up 2 || fail "the third did not wait"
    windows_now windows.json
    end_begins
    refuse_all
    finish refused "camera PromptLab, automation PromptLab"
    stop_triggers
    forget
}

# The same app again. Then Gatekeeper no longer logs its bundle ID.
sample_second_start() {
    begin gatekeeper-blocked-again
    start scripts/guest/gatekeeper.sh blocked-twice
    wait_for 20 prompts_up 1 || fail "no prompt"
    sleep 1
    refuse
    logger "$mark-raised"
    wait_for 20 prompts_up 1 || fail "no second prompt"
    sleep 1.5
    windows_now windows.json
    end_begins
    refuse
    finish refused "gatekeeper GatekeeperSample"
    stop_triggers
}

lock_screen() {
    vm-screen lock || fail "could not lock"
    wait_for 10 is_locked || fail "the screen did not lock"
}

# One prompt of each program that draws them, and then the lock.
sample_raised_before_lock() {
    begin raised-before
    local kind number=0
    for kind in camera keychain admin-password accessibility; do
        start scripts/guest/promptlab.sh "$kind"
        wait_for 30 prompts_up $((number += 1)) || fail "no prompt for $kind"
    done
    start scripts/guest/gatekeeper.sh blocked
    wait_for 30 prompts_up 5 || fail "no Gatekeeper dialog"
    sleep 1.5
    windows_now windows-unlocked.json
    lock_screen
    sleep 3
    windows_now windows.json
    # Half a minute later the display is turned off, and a shield covers it.
    wait_for 90 shows '.title == "Display 1 Shield"' || fail "no shield"
    sleep 1
    windows_now windows-later.json
    end_begins
    end_prompts
    finish killed "camera PromptLab, keychain PromptLab, password PromptLab, accessibility PromptLab, gatekeeper GatekeeperSample"
    stop_triggers
    forget
}

# tccutil knows only the apps that have been started.
[[ $1 == reminder ]] || open -n -W ~/verify-bin/LabHost.app --args /usr/bin/true || fail "LabHost"

case $1 in
reminder)
    pkill -x Safari
    sleep 3
    begin screen-recording-reminder
    screencapture -x "$raw/screen.png"
    wait_for 45 prompts_up 1 || fail "no reminder"
    sleep 1.5
    windows_now windows.json
    end_begins
    prompt-ui allow-screenshots || fail "could not answer"
    wait_for 10 prompts_up 0 || fail "the reminder did not go away"
    finish allowed "screen-recording-reminder tart-guest-agent"
    ;;
unlocked)
    sample_controls
    sample_all_prompts
    sample_second_start
    sample_two
    sample_two_on_the_screen
    sample_near_misses
    ;;
locked)
    screen=locked
    sample_raised_before_lock
    begin control-desktop
    sample_no_prompt
    sample_all_prompts
    ;;
*) exit 64 ;;
esac
