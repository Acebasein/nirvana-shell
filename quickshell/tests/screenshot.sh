#!/usr/bin/env bash
# Tests for scripts/screenshot, with stand-ins for the compositors, grim,
# slurp, wl-copy and the notifications: no real screenshot is taken, nothing
# is copied or shown, and nothing outside a temporary folder is changed.
# Exits nonzero if any check fails.
#
#     tests/screenshot.sh
set -u
S=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/scripts/screenshot
command -v jq >/dev/null || { echo "These tests need jq." >&2; exit 2; }
W=$(mktemp -d)
trap 'rm -rf -- "$W"' EXIT
n=0 bad=0 T=

mk() { # a stand-in: its name, its script
    printf '#!/usr/bin/env bash\n%s\n' "$2" >"$T/bin/$1"
    chmod +x "$T/bin/$1"
}

# A new home and set of stand-ins. They write what they were asked to $LOG.
fresh() {
    local t
    T=$(mktemp -d "$W/XXXXXX")
    mkdir "$T/bin" "$T/home"
    : >"$T/log"
    for t in bash cat date env find grep head jq mkdir mktemp rm sleep tail; do
        ln -s "$(type -P "$t")" "$T/bin/$t"
    done
    mk grim 'echo "grim $*" >>"$LOG"
[[ -z ${GRIM_FAIL-} ]] || { echo "no output" >&2; exit 1; }
printf "x\0\0\0IEND1234" >"${@: -1}"'
    # (as strict about its input as slurp is)
    mk slurp 'while IFS= read -r l || [[ -n $l ]]; do
    echo "box $l" >>"$LOG"
    [[ $l =~ ^-?[0-9]+,-?[0-9]+\ [0-9]+x[0-9]+ ]] || { echo "invalid box format: $l" >&2; exit 1; }
done
[[ -z ${ESC-} ]] || { echo "selection cancelled" >&2; exit 1; }
[[ -z ${SLURP_FAIL-} ]] || { echo "no wl_shm" >&2; exit 1; }
echo "1,2 30x40"'
    mk wl-copy 'cat >/dev/null; echo "wl-copy $*" >>"$LOG"; exit "${COPY_FAIL:-0}"'
    mk notify-send 'echo "notify ${@: -1}" >>"$LOG"'
    mk gdbus 'echo "announce $*" >>"$LOG"'
    mk niri 'echo "niri $*" >>"$LOG"
case $* in
    *focused-output) echo "{\"name\": \"DP-1\"}" ;;
    *screenshot-window*) [[ -n ${NOWIN-} ]] || printf "x\0\0\0IEND1234" >"${@: -1}" ;;
esac'
    # (Hyprland 0.57: a named workspace has no id)
    mk hyprctl 'case $1 in
    monitors) cat <<J
[{"name": "A", "focused": false, "activeWorkspace": {"address": "name:web", "type": "named", "name": "web"},
  "specialWorkspace": {"address": "", "type": "", "name": ""}},
 {"name": "HDMI-A-1", "focused": true, "activeWorkspace": {"address": "2", "id": 2, "name": "2"},
  "specialWorkspace": {"address": "", "name": ""}}]
J
    ;;
    clients) cat <<J
[{"mapped": true, "hidden": false, "at": [10, 20], "size": [300, 200], "workspace": {"address": "2", "id": 2, "name": "2"}},
 {"mapped": true, "hidden": false, "at": [-900, 5], "size": [50, 60], "workspace": {"address": "name:web", "name": "web"}},
 {"mapped": true, "hidden": false, "at": [7, 7], "size": [7, 7], "workspace": {"address": "5", "id": 5, "name": "5"}}]
J
    ;;
    activewindow) [[ -n ${NOWIN-} ]] && echo "{}" || echo "{\"at\": [10, 20], \"size\": [300, 200]}" ;;
esac'
}

# check NAME CODE FILES HAS NOT [VAR=VALUE...] -- ARGS...: it exits with CODE
# and leaves FILES pictures; the log matches HAS and doesn't match NOT.
# ONLY=1: with nothing but the stand-ins to run.
check() {
    local name=$1 code=$2 files=$3 has=$4 not=$5 vars=() path=$T/bin:$PATH rc count
    shift 5
    while [[ $1 != -- ]]; do vars+=("$1"); shift; done
    shift
    [[ -z ${ONLY-} ]] || path=$T/bin
    env -i PATH="$path" HOME="$T/home" LOG="$T/log" ${vars[@]+"${vars[@]}"} "$BASH" "$S" "$@" >"$T/out" 2>&1 </dev/null
    rc=$?
    count=$(find "$T/home" -name '*.png' | wc -l)
    n=$((n + 1))
    if [[ $rc == "$code" && $count == "$files" ]] && { [[ -z $has ]] || grep -qE -- "$has" "$T/log"; } &&
        ! { [[ -n $not ]] && grep -qE -- "$not" "$T/log"; }; then
        echo "ok   $name"
    else
        bad=1
        echo "FAIL $name (exit $rc, $count pictures)"
        sed 's/^/     /' "$T/log" "$T/out"
    fi
}

N=NIRI_SOCKET=/run/x.sock H=HYPRLAND_INSTANCE_SIGNATURE=abc

fresh; check "niri: the focused output" 0 1 'grim -o DP-1' notify $N -- save output
fresh; check "niri: an area, without boxes" 0 1 'grim -g 1,2 30x40' '^box|notify' $N -- copy area
fresh; check "niri: every screen" 0 1 '^grim /' notify $N -- copysave screen
fresh; check "niri: the window" 0 1 'screenshot-window --path' notify $N -- save active
fresh; check "niri: no window focused" 1 0 'notify no window' announce $N NOWIN=1 -- save active
fresh; check "Hyprland: the focused output" 0 1 'grim -o HDMI-A-1' notify $H -- save output
fresh; check "Hyprland: an area, with the windows in sight as boxes" 0 1 'box -900,5 50x60' 'box 7,7|notify' $H -- save area
fresh; check "Hyprland: the window" 0 1 'grim -g 10,20 300x200' notify $H -- save active
fresh; check "Hyprland: no window focused" 1 0 'notify no window' announce $H NOWIN=1 -- save active
fresh; check "Hyprland: every screen, copied too" 0 1 'wl-copy --type' notify $H -- copysave screen
fresh; check "both set, on niri" 0 1 'grim -o DP-1' notify $H $N XDG_CURRENT_DESKTOP=niri -- save
fresh; check "both set, on Hyprland" 0 1 'grim -o HDMI' notify $H $N XDG_CURRENT_DESKTOP=Hyprland -- save
fresh; check "neither: no output, and says so" 1 0 "notify can't reach" announce -- save
fresh; check "neither: an area still works" 0 1 'grim -g' notify -- save area
for v in $N $H; do
    [[ $v == "$N" ]] && c=niri || c=Hyprland
    fresh; check "$c: escaped, nothing and not a word" 0 0 '' 'grim|notify|announce' $v ESC=1 -- save area
    fresh; check "$c: slurp fails" 1 0 'notify slurp: no wl_shm' announce $v SLURP_FAIL=1 -- save area
    fresh; check "$c: grim fails" 1 0 'notify no output' announce $v GRIM_FAIL=1 -- save
    fresh; check "$c: copy can't copy: a failure, no draft left" 1 0 "notify it couldn't" announce $v COPY_FAIL=1 -- copy screen
    fresh; check "$c: copysave can't copy: saved, and says it isn't copied" 0 1 'announce .*saved, but not copied' notify $v COPY_FAIL=1 -- copysave screen
    for t in grim slurp jq; do
        fresh; rm "$T/bin/$t"
        [[ $t == jq ]] && what=output || what=area
        ONLY=1 check "$c: no $t" 1 0 "notify $t isn't installed" announce $v -- save $what
    done
    fresh; : >"$T/home/Pictures"
    check "$c: a folder that can't be made" 1 0 "notify can't write" announce $v -- save
done

echo
echo "$n checks: $( ((bad)) && echo FAILURES || echo all passed)"
exit "$bad"
