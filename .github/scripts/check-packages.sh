#!/usr/bin/env bash
# Checks the packages Nirvana Shell depends on against Arch's package
# databases and the AUR, for CI. Read-only: it changes nothing, and it
# expects synced databases (`pacman -Syu` first, in a disposable container).
#
#     .github/scripts/check-packages.sh [dependencies.txt] [install.sh]
#
# The packages come from the dependency manifest, quickshell/dependencies.txt,
# which install.sh installs from too. Its lines are checked with the same
# rules install.sh applies (a line it would refuse fails here as well):
#
#   official (any group): must be in an official repository, core or extra.
#     One that is only in the AUR, or nowhere, fails: pacman can't install it.
#   aur (optional only): must be in the AUR and not in an official
#     repository; one that became official fails too, so it gets reclassified
#     rather than missed.
#
# install.sh itself is held to installing from the manifest: no package list
# of its own, and exactly one install command, INSTALL_CMD below, of the
# packages it found missing. Anything else there that installs packages stops
# the check. That part reads install.sh as text, line by line, on purpose not
# as a Bash parser: it doesn't see packages installed through indirection (a
# variable or alias for the tool, eval, a wrapper function, a command built in
# a string), over \ continuations or in heredocs, nor by other files; and a
# harmless line naming a package tool with an install option (an echo telling
# you to run pacman -Syu, say) stops it. Which packages install.sh really
# installs is tested by quickshell/tests/installer.sh, with mock pacman.
#
# Exits 0 if all are found where they should be, 1 if some aren't, and 2 if
# it couldn't check: no pacman, empty or unreadable databases, the AUR not
# answering or answering inconsistently, a malformed manifest, or install.sh
# no longer laid out as expected. A failed check is never reported as
# packages missing, nor as all found. Its tests, with mock pacman and AUR
# answers: .github/scripts/check-packages.test.sh
set -uo pipefail

MANIFEST=${1:-quickshell/dependencies.txt}
INSTALLER=${2:-quickshell/install.sh}
# The one command in install.sh that installs packages, and its list.
INSTALL_CMD='sudo pacman -S --needed "${pkgs[@]}" || rc=$?'
INSTALL_LIST='local pkgs=("${MISSING_PKGS[@]}")'
AUR_RPC=${AUR_RPC:-https://aur.archlinux.org/rpc/v5/info}

cant() { echo "couldn't check: $*" >&2; exit 2; }
trim() { local x=$1; x=${x#"${x%%[![:space:]]*}"}; printf '%s' "${x%"${x##*[![:space:]]}"}"; }

T=$(mktemp -d) || cant "no temporary folder"
trap 'rm -rf -- "$T"' EXIT

[[ -f $MANIFEST && -r $MANIFEST ]] || cant "$MANIFEST not found"
[[ -r $INSTALLER ]] || cant "$INSTALLER not found"
for c in pacman curl jq awk; do
    command -v "$c" >/dev/null || cant "$c is not installed"
done

# ── The manifest ─────────────────────────────────────────────────────────────
# The rules of install.sh's read_manifest().
: >"$T/required"
: >"$T/optional"
: >"$T/seen"
n=0
while IFS= read -r line || [[ -n $line ]]; do
    n=$((n + 1))
    line=${line%%#*}
    [[ $line =~ ^[[:space:]]*$ ]] && continue
    type= group= name= source= extra=
    read -r type group name source extra <<<"$line"
    [[ $type == pkg && -n $source && -z $extra ]] || cant "$MANIFEST:$n: not a 'pkg GROUP NAME SOURCE' line"
    case $group in base | hyprland | niri | extras | shell | optional) ;; *) cant "$MANIFEST:$n: unknown group $group" ;; esac
    [[ $name =~ ^[a-z0-9@_+][a-z0-9@._+-]*$ ]] || cant "$MANIFEST:$n: not a package name: $name"
    case $source in official | aur) ;; *) cant "$MANIFEST:$n: unknown source $source" ;; esac
    [[ $source == aur && $group != optional ]] && cant "$MANIFEST:$n: only optional packages may come from the AUR"
    grep -qxF -- "$name" "$T/seen" && cant "$MANIFEST:$n: $name is listed twice"
    echo "$name" >>"$T/seen"
    if [[ $source == official ]]; then echo "$name" >>"$T/required"; else echo "$name" >>"$T/optional"; fi
done <"$MANIFEST"
[[ -s $T/required ]] || cant "$MANIFEST lists no official packages"
sort -u -o "$T/required" "$T/required"
sort -u -o "$T/optional" "$T/optional"
sort -u "$T/required" "$T/optional" >"$T/queried"

# ── install.sh installs from it ──────────────────────────────────────────────

# install.sh's lines, without comment lines.
grep -nvE '^[[:space:]]*#' "$INSTALLER" >"$T/code"
grep -qF 'MANIFEST="$SRC_DIR/dependencies.txt"' "$T/code" || cant "install.sh no longer reads dependencies.txt as expected: update this check"
# (MISSING_PKGS is the packages it found missing, from the manifest: allowed
# only empty, or as those.)
lists=$(grep -vE '^[0-9]+:[[:space:]]*MISSING_PKGS=(\(\)|\("\$\{missing\[@\]\}"\))[[:space:]]*$' "$T/code" |
    grep -oE '(^|[^A-Za-z0-9_])[A-Za-z0-9_]*_PKGS\+?=\(' | sed -E 's/^[^A-Za-z0-9_]//; s/\+?=\($//' | sort -u | paste -sd ' ')
[[ -z $lists ]] || cant "install.sh has a package list of its own ($lists): packages belong in $MANIFEST"
[[ $(grep -cF -- "$INSTALL_LIST" "$T/code") == 1 ]] || cant "install.sh should build its install list once, as $INSTALL_LIST: update this check"

# Exactly one line in all of install.sh installs packages, and it must be
# INSTALL_CMD exactly, with nothing before or after it. An installing line is
# one naming a package tool (pacman, an AUR helper, makepkg) with an install
# option anywhere on it (-S…, -U…, --sync, --upgrade), in any order. Options
# that only print (-Sp, -Sddp: an -S with a p in it) install nothing.
PRINT_ONLY='(^|[[:space:]])-[A-Za-z]*(S[A-Za-z]*p|p[A-Za-z]*S)[A-Za-z]*([[:space:]]|$)'
TOOL='(^|[^A-Za-z0-9_-])(pacman|yay|paru|pamac|trizen|pikaur|aura|makepkg)([^A-Za-z0-9_-]|$)'
OPTION='(^|[[:space:]"'"'"'=])(-[A-Za-z]*[SU][A-Za-z]*|--sync|--upgrade)([[:space:]"'"'"';)]|$)'
grep -E "$TOOL" "$T/code" | sed -E "s/$PRINT_ONLY/ /g" | grep -E "$OPTION" >"$T/installs.lines"
# (the lines as written, not as filtered)
cut -d: -f1 "$T/installs.lines" | while IFS= read -r l; do grep -m 1 "^$l:" "$T/code"; done >"$T/installs"
grep -E '(^|[^A-Za-z0-9_-])makepkg([^A-Za-z0-9_-]|$)' "$T/code" >>"$T/installs"
sort -u -o "$T/installs" "$T/installs"
[[ $(wc -l <"$T/installs") == 1 && $(trim "$(cut -d: -f2- "$T/installs")") == "$INSTALL_CMD" ]] ||
    cant "install.sh should install packages with exactly one command, $INSTALL_CMD; found: $(cut -d: -f2- "$T/installs" | sed 's/^[[:space:]]*//' | paste -sd '|')"

# ── The official databases ───────────────────────────────────────────────────
# They must be there and hold what they always do.
for r in core extra; do
    pacman -Slq "$r" >"$T/$r" 2>"$T/err" || cant "pacman can't read the $r database: $(head -c 300 "$T/err")"
done
grep -qx pacman "$T/core" || cant "the core database is empty or incomplete: sync it with pacman -Syu"
[[ $(wc -l <"$T/extra") -ge 1000 ]] || cant "the extra database is empty or incomplete: sync it with pacman -Syu"
sort -u "$T/core" "$T/extra" >"$T/official"

# ── The AUR ──────────────────────────────────────────────────────────────────
# One query for everything, so the AUR-only required packages are named too.
# The answer must be whole and consistent; a package absent from such an
# answer is one the AUR doesn't have.
query=()
while IFS= read -r p; do query+=(--data-urlencode "arg[]=$p"); done <"$T/queried"
curl -fsS --retry 3 --retry-delay 5 --max-time 60 -G "$AUR_RPC" "${query[@]}" >"$T/aur.json" 2>"$T/err" ||
    cant "the AUR didn't answer: $(head -c 300 "$T/err")"
odd() { cant "the AUR's answer $1: $(head -c 300 "$T/aur.json")"; }
jq -e . "$T/aur.json" >/dev/null 2>&1 || odd "isn't JSON"
jq -e 'type == "object" and (has("error") | not)' "$T/aur.json" >/dev/null || odd "is an error"
jq -e '.version == 5 and .type == "multiinfo"' "$T/aur.json" >/dev/null || odd "isn't a version 5 multiinfo answer"
jq -e '(.results | type) == "array" and (.resultcount | type) == "number" and .resultcount == (.results | length)' "$T/aur.json" >/dev/null ||
    odd "has a result count that doesn't match its results"
jq -e 'all(.results[]; type == "object" and (.Name | type) == "string" and .Name != "")' "$T/aur.json" >/dev/null ||
    odd "has results without a package name"
# \A and \z, since jq's $ also matches before a final newline.
jq -e 'all(.results[]; .Name | test("\\A[a-z0-9@_+][a-z0-9@._+-]*\\z"))' "$T/aur.json" >/dev/null ||
    odd "has a result whose name isn't a package name"
jq -r '.results[].Name' "$T/aur.json" >"$T/aur-all"
sort -u "$T/aur-all" >"$T/aur"
[[ $(wc -l <"$T/aur-all") == $(wc -l <"$T/aur") ]] || odd "names a package more than once"
unasked=$(comm -23 "$T/aur" "$T/queried" | paste -sd ' ')
[[ -z $unasked ]] || odd "names packages that weren't asked for ($unasked)"

# ── Results ──────────────────────────────────────────────────────────────────

in_list() { grep -qxF -- "$1" "$2"; }
bad=0

echo "## Required: official repositories"
while IFS= read -r p; do
    if in_list "$p" "$T/core"; then
        echo "ok   $p (core)"
    elif in_list "$p" "$T/extra"; then
        echo "ok   $p (extra)"
    elif by=$(pacman -Sddp --print-format '%r/%n' -- "$p" 2>/dev/null) && [[ $by =~ ^(core|extra)/[^[:space:]]+$ ]]; then
        echo "ok   $p (provided by $by)"
    elif in_list "$p" "$T/aur"; then
        echo "FAIL $p is only in the AUR: pacman can't install it"
        bad=1
    else
        echo "FAIL $p is in neither the official repositories nor the AUR"
        bad=1
    fi
done <"$T/required"

echo "## Optional: AUR"
while IFS= read -r p; do
    if in_list "$p" "$T/official"; then
        echo "FAIL $p is now in an official repository: reclassify it"
        bad=1
    elif in_list "$p" "$T/aur"; then
        info=$(jq -r --arg p "$p" '.results[] | select(.Name == $p) |
            [if .Maintainer == null then "orphaned" else empty end,
             if .OutOfDate != null then "flagged out of date" else empty end] | join(", ")' "$T/aur.json")
        echo "ok   $p (AUR${info:+; $info})"
    else
        echo "FAIL $p is not in the AUR"
        bad=1
    fi
done <"$T/optional"

if ((bad)); then echo "Some packages aren't where they should be (above)."; else echo "All packages found where they should be."; fi
exit "$bad"
