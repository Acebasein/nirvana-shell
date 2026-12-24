#!/usr/bin/env bash
# Checks the fonts Nirvana Shell's installer fetches, for CI and by hand.
# Read-only: downloads go to a temporary folder, and nothing is installed.
#
#     .github/scripts/check-fonts.sh [--download] [fonts.txt] [install.sh] [quickshell/]
#
# Always, offline:
#   - every line of the manifest, quickshell/fonts.txt, by install.sh's rules:
#     full commit SHAs, checksums, sizes, licences, plain paths;
#   - install.sh downloads only from it: no font address of its own, and one
#     curl command;
#   - every font family the shell's QML names comes from the manifest, from a
#     package in dependencies.txt (FROM_PACKAGES below), or is a gap known
#     about (KNOWN_GAPS). Families are found as text, by the names the QML
#     gives them ("display: ...", "font.family: ..."), so one named in some
#     other way isn't noticed.
# With --download, also, from the real addresses:
#   - every font is there, with the size, checksum and family listed;
#   - the licence next to it, at that commit, is the one listed.
#
# Exits 0 if all is right, 1 if something isn't, and 2 if it couldn't check
# (a malformed manifest, no network, a tool missing). A failed download is
# never reported as a wrong font, nor as a right one. Its tests, with a mock
# curl: .github/scripts/check-fonts.test.sh
set -uo pipefail

DOWNLOAD=0
[[ ${1-} == --download ]] && { DOWNLOAD=1; shift; }
MANIFEST=${1:-quickshell/fonts.txt}
INSTALLER=${2:-quickshell/install.sh}
SHELL_DIR=${3:-quickshell}

# Families that come with Arch packages: FAMILY=PACKAGE.
FROM_PACKAGES=(
    "Adwaita Sans=adwaita-fonts"
    "CaskaydiaCove NF=ttf-cascadia-code-nerd"
    "DejaVu Sans=ttf-dejavu"
    "Iosevka Nerd Font=ttf-iosevka-nerd"
    "JetBrainsMono Nerd Font=ttf-jetbrains-mono-nerd"
    "Material Design Icons=ttf-nerd-fonts-symbols" # its glyphs, by fallback
    "Noto Sans=noto-fonts"
    "Noto Sans CJK JP=noto-fonts-cjk"
    "Noto Serif=noto-fonts"
    "Noto Serif CJK JP=noto-fonts-cjk"
    "Noto Serif CJK SC=noto-fonts-cjk"
    "Symbols Nerd Font=ttf-nerd-fonts-symbols"
)
# Families nothing provides: the shell falls back to other type for them.
# Their licences aren't known, so they aren't fetched (see the README).
KNOWN_GAPS=("ESPACION" "Fragile Bombers" "KogniGear")
# The most a licence file may be, in bytes (they're 4 to 12 KB).
LICENCE_MAX=65536
# What the shell's QML calls the properties that hold a family.
KEYS='family|\w*[fF]ont\w*|display|body|ui|mono|cjk|book|sans|serif|caps|brush|numeral|icons|engraved|stencil\w*|cond|masthead|headline|kana|marquee|arcane|blackletter|gotisch|face|material|clock'

cant() { echo "couldn't check: $*" >&2; exit 2; }
bad=0
ok() { echo "ok   $*"; }
fail() { echo "FAIL $*"; bad=1; }

for c in awk grep sed sort tr wc stat sha256sum mktemp find; do
    command -v "$c" >/dev/null || cant "$c is not installed"
done
printf 'x\n' | grep -qP 'x' 2>/dev/null || cant "grep can't match Perl-style patterns (grep -P)"
[[ -f $MANIFEST && -r $MANIFEST ]] || cant "$MANIFEST not found"
[[ -r $INSTALLER ]] || cant "$INSTALLER not found"
[[ -r $SHELL_DIR/dependencies.txt ]] || cant "$SHELL_DIR/dependencies.txt not found"
T=$(mktemp -d) || cant "no temporary folder"
trap 'rm -rf -- "$T"' EXIT

# ── The manifest ─────────────────────────────────────────────────────────────
# The rules of install.sh's read_fonts().
declare -A SRC=() SEEN=()
: >"$T/fonts"    # NAME|LICENCE|SIZE|SHA256|URL|LICENCE-URLS|FAMILY
: >"$T/families"
n=0
while IFS= read -r line || [[ -n $line ]]; do
    n=$((n + 1))
    line=${line%%#*}
    [[ $line =~ ^[[:space:]]*$ ]] && continue
    type='' a='' b='' c='' rest=''
    read -r type a b c rest <<<"$line"
    at=$MANIFEST:$n
    case $type in
        source)
            [[ -n $c && -z $rest ]] || cant "$at: not a 'source NAME REPOSITORY COMMIT' line"
            [[ $a =~ ^[a-z0-9-]+$ && -z ${SRC[$a]-} ]] || cant "$at: not a new source name: $a"
            [[ $b =~ ^https://raw\.githubusercontent\.com/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] ||
                cant "$at: not a GitHub raw-file address: $b"
            [[ $c =~ ^[0-9a-f]{40}$ ]] || cant "$at: not a full commit SHA: $c"
            SRC[$a]=$b/$c ;;
        font)
            size=$c sum='' file='' path='' family=''
            read -r sum file path family <<<"$rest"
            [[ -n $family ]] || cant "$at: not a 'font SOURCE LICENCE SIZE SHA256 FILE PATH FAMILY' line"
            [[ -n ${SRC[$a]-} ]] || cant "$at: unknown source $a"
            case $b in OFL-1.1 | Apache-2.0) ;; *) cant "$at: unknown licence $b" ;; esac
            [[ $size =~ ^[1-9][0-9]{0,8}$ ]] || cant "$at: not a size: $size"
            [[ $sum =~ ^[0-9a-f]{64}$ ]] || cant "$at: not a SHA-256: $sum"
            [[ $path =~ ^[A-Za-z0-9][][A-Za-z0-9.,_/-]*\.ttf$ && $path != *..* && $path != *//* ]] ||
                cant "$at: not a plain path to a .ttf: $path"
            [[ $file == - ]] && file=${path##*/}
            [[ $file =~ ^[A-Za-z0-9][][A-Za-z0-9.,_-]*\.ttf$ && $file != *..* ]] || cant "$at: not a plain .ttf name: $file"
            [[ $family =~ ^[A-Za-z0-9][A-Za-z0-9\ ]*$ ]] || cant "$at: not a family name: $family"
            [[ -z ${SEEN[$file]-} ]] || cant "$at: $file is listed twice"
            SEEN[$file]=1
            url=${SRC[$a]}/$path
            url=${url//\[/%5B}
            url=${url//\]/%5D}
            # Google Fonts keeps each family's licence in its folder, under a
            # name of its own for each; the icons' is their repository's.
            if [[ $a == google-fonts ]]; then
                case $b in OFL-1.1) lic=${url%/*}/OFL.txt ;; *) lic=${url%/*}/LICENSE.txt ;; esac
            else
                lic=${SRC[$a]}/LICENSE
            fi
            printf '%s|%s|%s|%s|%s|%s|%s\n' "$file" "$b" "$size" "$sum" "$url" "$lic" "$family" >>"$T/fonts"
            echo "$family" >>"$T/families" ;;
        *) cant "$at: neither a source nor a font line" ;;
    esac
done <"$MANIFEST"
[[ -s $T/fonts ]] || cant "$MANIFEST lists no fonts"
count=$(wc -l <"$T/fonts")
ok "$count fonts listed, each with a licence, a size and a checksum, from ${#SRC[@]} pinned commits"

# ── install.sh fetches only from it ──────────────────────────────────────────
grep -vE '^[[:space:]]*#' "$INSTALLER" >"$T/code"
grep -qF 'FONTS="$SRC_DIR/fonts.txt"' "$T/code" || cant "install.sh no longer reads fonts.txt as expected: update this check"
# (read_fonts() holds addresses to a pattern with its dots escaped, which this
# doesn't match)
own=$(grep -nE 'raw\.githubusercontent\.com|fonts\.(googleapis|gstatic)\.com|https?://[^ "]*\.(ttf|otf|woff2?|zip)' "$T/code")
if [[ -z $own ]]; then ok "install.sh has no font address of its own"; else fail "install.sh has a font address of its own: $own"; fi
curls=$(grep -cE '(^|[^A-Za-z0-9_-])(curl|wget)[[:space:]]+-' "$T/code")
if [[ $curls == 1 ]] && grep -qF -- '-- "${FONT_URL[i]}"' "$T/code"; then
    ok "install.sh has one download command, of the manifest's addresses"
else
    fail "install.sh should have one download command, of \${FONT_URL[i]}; found $curls"
fi

# ── Families the shell names ─────────────────────────────────────────────────
for p in "${FROM_PACKAGES[@]}"; do
    awk -v p="${p#*=}" '$1 == "pkg" && $2 == "base" && $3 == p { f = 1 } END { exit !f }' "$SHELL_DIR/dependencies.txt" ||
        fail "${p%%=*} should come with ${p#*=}, which dependencies.txt doesn't always install"
    echo "${p%%=*}" >>"$T/families"
done
find "$SHELL_DIR" \( -path "$SHELL_DIR/packaging" -o -path "$SHELL_DIR/tests" \) -prune -o -name '*.qml' -print0 |
    xargs -0r grep -hvE '^[[:space:]]*//' |
    grep -oP "(?<![\w])($KEYS)\s*:\s*\"\K[A-Z][A-Za-z0-9 ]{2,}(?=\")" |
    grep -vxE '[IVXLC]+' | sort -u >"$T/named"
[[ $(wc -l <"$T/named") -ge 20 ]] || cant "found only $(wc -l <"$T/named") font families in the shell's QML: update this check"
missing=0
while IFS= read -r f; do
    grep -qxF -- "$f" "$T/families" && continue
    for g in "${KNOWN_GAPS[@]}"; do [[ $f == "$g" ]] && continue 2; done
    fail "the shell names the font $f, which nothing provides: add it to fonts.txt (its licence checked first) or here"
    missing=1
done <"$T/named"
((missing)) || ok "$(wc -l <"$T/named") font families named by the shell, all provided but ${#KNOWN_GAPS[@]} known gaps"
for g in "${KNOWN_GAPS[@]}"; do
    grep -qxF -- "$g" "$T/named" || fail "$g is listed as a known gap, but the shell doesn't name it: update this check"
    grep -qxF -- "$g" "$T/families" && fail "$g is listed as a known gap, but it's provided: update this check"
done

# ── The real files ───────────────────────────────────────────────────────────
if ((DOWNLOAD)); then
    for c in curl fc-scan; do command -v "$c" >/dev/null || cant "$c is not installed"; done
    # As install.sh does: no ~/.curlrc (-q, first), so certificates are checked
    # and redirects not followed. Fails if it's more than MAX-BYTES.
    get() { # URL FILE MAX-BYTES
        local rc=0
        curl -q -fsS --proto '=https' --connect-timeout 20 --max-time 300 --retry 3 --retry-delay 5 --retry-max-time 120 \
            --max-filesize "$3" -o "$2" -- "$1" 2>"$T/err" || rc=$?
        ((rc == 63)) && return 1 # curl's "maximum file size exceeded"
        ((rc == 0)) || cant "$1 didn't download: $(head -c 300 "$T/err")"
        [[ -f $2 ]] || cant "$1 gave no file"
        [[ $(stat -c %s "$2") -le $3 ]]
    }
    declare -A LIC=()
    good=0
    while IFS='|' read -r file licence size sum url lic family; do
        if ! get "$url" "$T/font.ttf" "$size"; then
            fail "$file is more than the $size bytes listed"
            continue
        fi
        gsize=$(stat -c %s "$T/font.ttf") gsum=$(sha256sum <"$T/font.ttf" | cut -d' ' -f1)
        if [[ $gsize != "$size" || $gsum != "$sum" ]]; then
            fail "$file is $gsize bytes, $gsum; listed as $size, $sum"
            continue
        fi
        if ! fc-scan --format '%{family}\n' "$T/font.ttf" 2>/dev/null | tr ',' '\n' | grep -qxF -- "$family"; then
            fail "$file isn't of the family $family: $(fc-scan --format '%{family}\n' "$T/font.ttf" 2>/dev/null | sort -u | head -n 3 | paste -sd ';')"
            continue
        fi
        if [[ -z ${LIC[$lic]-} ]]; then
            if ! get "$lic" "$T/licence" "$LICENCE_MAX"; then
                LIC[$lic]="more than $LICENCE_MAX bytes"
            elif grep -q 'SIL OPEN FONT LICENSE Version 1\.1' "$T/licence"; then
                LIC[$lic]=OFL-1.1
            elif tr -s ' \t\r\n' ' ' <"$T/licence" | grep -q 'Apache License Version 2\.0, January 2004'; then
                LIC[$lic]=Apache-2.0
            else
                LIC[$lic]=unknown
            fi
        fi
        if [[ ${LIC[$lic]} != "$licence" ]]; then
            fail "$file is listed as $licence, but $lic is ${LIC[$lic]}"
            continue
        fi
        good=$((good + 1))
        rm -f "$T/font.ttf"
    done <"$T/fonts"
    ((good == count)) && ok "all $count fonts downloaded, with the size, checksum, family and licence listed (${#LIC[@]} licence files read)"
fi

if ((bad)); then echo "The fonts need attention (above)."; else echo "All right."; fi
exit "$bad"
