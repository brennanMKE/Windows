#!/bin/bash
# Run prompt scenarios in a disposable macOS VM and say what passed.
#
# Usage: scripts/verify.sh [OPTIONS] [NAME...]
#
#   NAME            run only these scenarios. The default is all of them.
#   --working-tree  test the files as they are now. The default is the last
#                   commit. The scenarios and scripts come from there too.
#   --detector CMD  the command to test. It runs in the guest at the package's
#                   root, with the package's tools in PATH. The default is
#                   PromptProbe, which prints what PromptKit finds.
#   --dir DIR       take scenarios from this folder of the package instead of
#                   scripts/scenarios.
#   --with FOLDER   copy the programs in this folder of the host into the guest too,
#                   next to the package's tools, for a scenario that needs them.
#
# A scenario is a file DIR/NAME.scenario with one `key: value` per line:
#
#   trigger      command that causes the prompt, run by bash in the guest
#   kind         expected kind of prompt, or `none`
#   program      expected asking program, as a person would say it: the app that
#                macOS holds responsible or else the one that made the request.
#                `none` if it cannot be known. Not with `kind: none`
#   confidence   optional: certain, which is the default, or possible
#   accessing, requesting, responsible
#                optional: expected name of that process, or `none` if the log
#                does not tell it. Its start time must be known too, and the
#                responsible app must be among the accessing one's parents. Not
#                for accessibility, screen-recording and input-monitoring, where the
#                program may have ended.
#   within       time limit in seconds. With `none`, how long to keep looking.
#   sip          yes or no: whether it runs with System Integrity Protection on
#   text         optional: words that the prompt on the screen must contain
#   cause        optional: CAUSE CLIENT that macOS must log as the one cause of
#                the prompt. Like `text`, it is checked whatever the detector
#                says, and does not go with `kind: none`. For Accessibility,
#                macOS logs no cause. For the others:
#                  kTCCServiceCamera co.sstools.PromptLab   or another service
#                  kTCCServiceAppleEvents PromptLab         the app's name
#                  keychain PromptLab.app                   a file's name
#                  system.privilege.admin PromptLab.app     or another right
#                  local-network co.sstools.PromptLab
#                  gatekeeper-NotDeveloperID co.sstools.GatekeeperSample
#                                                           or another type
#   reset        optional: SERVICE [BUNDLE_ID] for the `tccutil reset` that
#                forgets the answer. Accessibility, ScreenCapture and the like
#                need the bundle ID, because the scripts use those grants.
#   fresh-clone  optional: yes if it needs a clone of its own
#   display      optional: WIDTHxHEIGHT of the screen, if not the image's own. Only with
#                `fresh-clone: yes`
#
# A case with more steps than that has `test` instead of `trigger` and `kind`: a
# command that does and checks everything. It passes if the command exits 0 within the
# time limit, and its last line is reported. Only within, sip, reset, fresh-clone and
# display go with it, and --detector does not count for it.
#
# The detector prints {"prompts": [{"kind": "...", "program": "...", "confidence":
# "...", "accessing": {"pid": N, "start": N, "name": "...", "parents": [{"pid": N}]},
# "requesting": {}, "responsible": {}}]}, and leaves out what it does not know. An
# exit code other than 0 counts as a failure.
#
# Each scenario gets one line: PASS, FAIL, or INFRA when the VM failed and the
# result is unknown. Lines go to stdout and progress to stderr. Results go to
# build/vm/<run ID>/, with one folder per scenario.
#
# Exit codes: 0 all passed and at least one ran, 1 something failed or nothing
# ran, 125 nothing failed but the VM did, 64 wrong usage or scenario file.

set -uo pipefail

# bash reads a script while it runs. The braces make it read all of this one
# first, so that editing it during a run does no harm.
{

repo=$(cd "$(dirname "$0")/.." && pwd) || exit 125
# shellcheck source=scripts/vm-lib.sh
source "$repo/scripts/vm-lib.sh"

usage_error() {
    echo "$*" >&2
    exit 64
}

source_tree=HEAD
detector=PromptProbe
dir=scripts/scenarios
names=()
with=
while (($#)); do
    case $1 in
    --working-tree) source_tree=working ;;
    --detector | --dir)
        (($# > 1)) || usage_error "$1 needs a value"
        if [[ $1 == --dir ]]; then dir=${2%/}; else detector=$2; fi
        shift
        ;;
    --with)
        [[ -d ${2-} ]] || usage_error "$1 needs a folder"
        with=$2
        shift
        ;;
    -h | --help)
        sed -n '2,/^$/s/^# \{0,1\}//p' "$0"
        exit 0
        ;;
    -*) usage_error "Unknown option: $1" ;;
    *) names+=("$1") ;;
    esac
    shift
done

vm_init || exit 125
out="$repo/build/vm/$VM_CLONE"
share="$VM_TMP/share"
src="$repo/build/verify/src"
mkdir -p "$out" "$share/bin" || exit 125
passed=0 failed=0 infra=0 pending=()

report() { # VERDICT NAME TEXT
    case $1 in
    PASS) passed=$((passed + 1)) ;;
    FAIL) failed=$((failed + 1)) ;;
    INFRA) infra=$((infra + 1)) ;;
    esac
    printf '%-5s %s: %s\n' "$@" | tee -a "$out/results.txt"
}

finish() {
    local rc=0
    if ((failed)) || ((passed + infra == 0)); then
        rc=1
    elif ((infra)); then
        rc=125
    fi
    {
        ((passed + failed + infra)) || echo "FAIL: no scenarios ran"
        echo "Total: $passed passed, $failed failed, $infra infra, in $SECONDS s"
    } | tee -a "$out/results.txt"
    vm_log "Exit code $rc. Results: ${out#"$repo"/}"
    exit "$rc"
}

# Report every scenario that has no result yet, and stop.
give_up() { # VERDICT TEXT
    local name
    for name in ${pending[@]+"${pending[@]}"}; do report "$1" "$name" "$2"; done
    finish
}

mark() { vm_log "[$SECONDS s] $*"; }

# --- Source and scenarios ---

vm_export_source "$repo" "$source_tree" "$share/src.tar" || exit 125
# Emptied, so that a deleted file does not stay. The build folder is kept.
rm -rf "$src"
mkdir -p "$src" && tar -x -C "$src" -f "$share/src.tar" || exit 125

if ((${#names[@]} == 0)); then
    for file in "$src/$dir"/*.scenario; do
        [[ -e $file ]] && names+=("$(basename "$file" .scenario)")
    done
fi

for name in ${names[@]+"${names[@]}"}; do
    [[ $name =~ ^[a-z0-9-]+$ && -f $src/$dir/$name.scenario ]] ||
        usage_error "No scenario $dir/$name.scenario in the source that is tested"
    [[ -e $out/$name ]] && usage_error "$name is named twice"
    mkdir -p "$out/$name"
    jq -Rn '
        [inputs | select(test("^\\s*(#|$)") | not)
            | capture("^(?<key>[a-z-]+):\\s*(?<value>.*\\S)\\s*$") // error("cannot read: \(.)")]
        | from_entries
        | . as $all | (keys - ["trigger", "kind", "program", "confidence", "accessing", "requesting", "responsible", "text", "cause", "within", "sip", "reset", "fresh-clone", "display", "test"]) as $unknown
        | if $unknown != [] then error("unknown: \($unknown | join(", "))")
          elif .test then (if keys - ["test", "within", "sip", "reset", "fresh-clone", "display"] != []
              then error("only within, sip, reset, fresh-clone and display go with test") else . end)
          elif (.trigger and .kind) | not then error("trigger and kind are required")
          elif (.kind == "none") == has("program") then error("program goes with a kind other than none")
          elif .kind == "none" and any("text", "cause", "confidence", "accessing", "requesting", "responsible"; . as $key | $all | has($key))
              then error("nothing but trigger, within, sip, reset and fresh-clone goes with kind none")
          elif (.confidence // "certain" | IN("certain", "possible")) | not then error("confidence must be certain or possible")
          elif (.cause // "x x" | test("^[A-Za-z.-]+ [^ ]+$")) | not then error("cause must be a cause and a client")
          else . end
        | if (.reset // "None" | test("^[A-Za-z]+( [A-Za-z0-9.-]+)?$")) | not then error("reset must be a service and optionally a bundle ID")
          elif (.reset // "" | IN("All", "Accessibility", "ScreenCapture", "PostEvent", "ListenEvent"))
              then error("reset of \(.reset) needs a bundle ID")
          elif (.within // "" | test("^[1-9][0-9]*$")) | not then error("within must be whole seconds")
          elif (.sip | IN("yes", "no")) | not then error("sip must be yes or no")
          elif (."fresh-clone" // "no" | IN("yes", "no")) | not then error("fresh-clone must be yes or no")
          elif (.display // "1x1" | test("^[1-9][0-9]*x[1-9][0-9]*$")) | not then error("display must be WIDTHxHEIGHT")
          elif has("display") and ."fresh-clone" != "yes" then error("display needs fresh-clone: yes")
          else . end' "$src/$dir/$name.scenario" >"$out/$name/scenario.json" ||
        usage_error "$dir/$name.scenario is not a valid scenario"
    pending+=("$name")
done
((${#pending[@]})) || finish

# --- Build ---

# On the host, where the build folder is kept: that takes seconds, and a clone
# would have to fetch and build everything. Nothing that is built runs here.
mark "Building"
vm_build_tools "$src" "$repo/build/verify/build" "$share/bin" >"$out/build.log" 2>&1 || {
    tail -20 "$out/build.log" >&2
    give_up FAIL "the build failed"
}
if [[ -n $with ]]; then
    find "$with" -maxdepth 1 -type f -exec cp {} "$share/bin/" \; || exit 125
fi

# --- The VM ---

vm_ready='' vm_sip=no

# Have a clone with SIP as asked ($1). Turning it on takes a restart, and it is
# never turned off again, so that needs a new clone.
need_vm() {
    if [[ -n $vm_ready && $vm_sip == yes && $1 == no ]]; then vm_ready=''; fi
    if [[ -z $vm_ready ]]; then
        mark "Starting a clone"
        vm_sip=no
        if [[ -z $VM_LEASED ]]; then vm_start "$share"; else vm_replace; fi || return 1
        mark "Preparing the guest"
        vm_prepare_guest first || return 1
        vm_ready=1
    fi
    if [[ $1 == yes && $vm_sip == no ]]; then
        mark "Turning on SIP"
        vm_ready=''
        vm_enable_sip || return 1
        mark "Preparing the guest"
        vm_prepare_guest again || return 1
        vm_ready=1 vm_sip=yes
    fi
}

run_scenario() {
    local name=$1 verdict text dest=$out/$1 rc=0
    mark "Running $name"
    # shellcheck disable=SC2016
    vm_exec $(($(jq -r .within "$dest/scenario.json") + 60)) /bin/zsh -c '
        mkdir -p ~/verify/"$1" && print -r -- "$2" >~/verify/"$1"/scenario.json &&
        cd ~/src && scripts/guest/scenario.sh run ~/verify/"$1" "$3"' \
        zsh "$name" "$(cat "$dest/scenario.json")" "$detector" >"$dest/guest.log" 2>&1 || rc=$?
    vm_copy_out "verify/$name" "$dest" || rc=125
    if ((rc)) || ! verdict=$(jq -er .verdict "$dest/result.json" 2>/dev/null); then
        vm_ready=''
        report INFRA "$name" "no result (code $rc): $(tail -1 "$dest/guest.log")"
        return
    fi
    text=$(jq -r '"expected \(.expected); got \(.actual)" +
        if .on_screen != "" then "; on screen: \(.on_screen)" else "" end' "$dest/result.json")
    report "$verdict" "$name" "$text"
    if [[ $(jq .clean "$dest/result.json") != true ]]; then
        vm_log "$name left something behind, so the next scenario gets a new clone"
        vm_ready=''
    fi
}

field() { jq -r --arg key "$2" '.[$key] // "no"' "$out/$1/scenario.json"; }

# Those that share a clone come first, and SIP off before SIP on, so that one
# clone can serve them all.
queue=()
for wanted in "no no" "no yes" "yes no" "yes yes"; do
    for name in "${pending[@]}"; do
        [[ "$(field "$name" fresh-clone) $(field "$name" sip)" == "$wanted" ]] && queue+=("$name")
    done
done
pending=("${queue[@]}")

while ((${#pending[@]})); do
    name=${pending[0]}
    [[ $(field "$name" fresh-clone) == yes ]] && vm_ready=''
    VM_DISPLAY=$(field "$name" display)
    [[ $VM_DISPLAY == no ]] && VM_DISPLAY=
    need_vm "$(field "$name" sip)" || give_up INFRA "the VM did not start"
    pending=(${pending[@]+"${pending[@]:1}"})
    run_scenario "$name"
done
mark "Done"
finish

}
