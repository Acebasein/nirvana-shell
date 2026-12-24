#!/usr/bin/env bash
# Tests for check-fonts.sh, with a mock curl and fc-scan, and altered copies
# of the font manifest, install.sh and the shell's QML. Nothing is fetched,
# and nothing outside a temporary folder is changed. Exits nonzero if any
# check fails.
#
#     .github/scripts/check-fonts.test.sh
set -u
HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
ROOT=$(cd -- "$HERE/../.." && pwd)
W=$(mktemp -d)
trap 'rm -rf -- "$W"' EXIT
n=0 bad=0

# Only these tools, so a real curl is never reached.
BASE=$W/base
mkdir "$BASE" "$W/mock"
for c in bash env awk grep sed sort tr wc stat sha256sum mktemp find xargs cut paste head rm cat; do
    p=
    for d in /usr/bin /bin; do [[ -x $d/$c ]] && { p=$d/$c; break; }; done
    [[ -n $p ]] || p=$(type -P "$c") || { echo "the tests need $c"; exit 2; }
    ln -s "$p" "$BASE/$c"
done
# Mock curl: "font bytes of NAME" for a font; the licence that goes with a
# licence file's name. $D/bad has "TEXT-IN-URL HOW" lines: fail, wrong, licence
# (another text), toobig (as curl stopping at --max-filesize) or long (more
# than that, as from a curl that doesn't stop). Calls go to $D/calls.
cat >"$W/mock/curl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$D/calls"
while (($#)); do case $1 in -o) out=$2; shift ;; --) url=$2; shift ;; esac; shift; done
how=$(while read -r t h; do [[ $url == *"$t"* ]] && echo "$h"; done <"$D/bad")
case $how in
    fail) echo "curl: (22) The requested URL returned error: 404" >&2; exit 22 ;;
    wrong) echo "other bytes" >"$out"; exit ;;
    toobig) echo "curl: (63) Maximum file size exceeded" >&2; exit 63 ;;
    long) head -c 100000 /dev/zero >"$out"; exit ;;
    licence) echo "All rights reserved." >"$out"; exit ;;
esac
case $url in
    */OFL.txt) echo "SIL OPEN FONT LICENSE Version 1.1 - 26 February 2007" >"$out" ;;
    */LICENSE.txt | */LICENSE) printf '   Apache License\n      Version 2.0, January 2004\n' >"$out" ;;
    *) printf 'font bytes of %s\n' "${url##*/}" >"$out" ;;
esac
EOF
# Mock fc-scan: the family the manifest has for a file with those bytes.
cat >"$W/mock/fc-scan" <<'EOF'
#!/usr/bin/env bash
s=$(sha256sum <"${!#}" | cut -d' ' -f1)
f=$(awk -v s="$s" '$1 == s { $1 = ""; sub(/^ /, ""); print; exit }' "$D/families")
echo "$f,$f Medium"
EOF
chmod 755 "$W"/mock/*

# The world as it is, with the sizes and checksums of what the mock gives.
TPL=$W/tpl
mkdir "$TPL"
cp "$ROOT/quickshell/install.sh" "$ROOT/quickshell/dependencies.txt" "$TPL/"
(cd "$ROOT/quickshell" && find . \( -path ./packaging -o -path ./tests \) -prune -o -name '*.qml' -print0 | xargs -0 cp --parents -t "$TPL")
: >"$TPL/families"
: >"$TPL/bad"
while IFS= read -r line; do
    if [[ $line == font\ * ]]; then
        read -r _ src lic _ _ file path family <<<"$line"
        name=${path##*/}; name=${name//\[/%5B}; name=${name//\]/%5D}
        printf 'font bytes of %s\n' "$name" >"$W/f"
        sum=$(sha256sum "$W/f" | cut -d' ' -f1)
        line="font $src $lic $(stat -c %s "$W/f") $sum $file $path $family"
        echo "$sum $family" >>"$TPL/families"
    fi
    printf '%s\n' "$line"
done <"$ROOT/quickshell/fonts.txt" >"$TPL/fonts.txt"
D=$W/data
fresh() { rm -rf "$D"; cp -a "$TPL" "$D"; }
manifest() { sed -i "$1" "$D/fonts.txt"; }
installer() { sed -i "/^FONTS=/a $1" "$D/install.sh"; }
qml() { printf '%s\n' "$1" >"$D/Extra.qml"; }

# expect NAME CODE PATTERN [--download]: the check exits CODE, with PATTERN in
# its output, and says all's right only then.
expect() {
    n=$((n + 1))
    local out code
    out=$(env -i PATH="${CHECK_PATH:-$W/mock:$BASE}" D="$D" bash "$HERE/check-fonts.sh" ${4-} "$D/fonts.txt" "$D/install.sh" "$D" 2>&1)
    code=$?
    if [[ $code == "$2" ]] && grep -qE -- "$3" <<<"$out" && { [[ $2 == 0 ]] || ! grep -q "All right" <<<"$out"; }; then
        echo "ok   $1"
    else
        echo "FAIL $1 (exit $code, wanted $2 and /$3/)"
        sed 's/^/     | /' <<<"$out" | tail -n 8
        bad=1
    fi
}

echo "## As they are"
fresh; expect "offline" 0 "All right"
fresh; CHECK_PATH=$BASE expect "offline needs no curl" 0 "All right"
fresh; expect "with downloads" 0 "fonts downloaded, with the size, checksum, family and licence listed" --download

# Each call: -q first (so no ~/.curlrc), limits on each try and on retrying,
# the font's own size as the most it may be, and one limit for the licences.
args_ok() {
    local call url name max want fonts=0 licences=0
    while IFS= read -r call; do
        [[ $call == "-q "* && $call == *" --proto =https "* && $call == *" --max-time "[1-9]* && $call == *" --retry-max-time "[1-9]* ]] || return 1
        grep -qE ' (-L|--location[a-z-]*|-k|--insecure) ' <<<"$call" && return 1
        max=${call#* --max-filesize }; max=${max%% *}
        url=${call##* }; name=${url##*/}
        if [[ $name == *.ttf ]]; then
            name=${name//%5B/[}; name=${name//%5D/]}
            want=$(awk -v n="/$name" '$1 == "font" && substr($7, length($7) - length(n) + 1) == n { print $4 }' "$D/fonts.txt")
            fonts=$((fonts + 1))
        else
            want=65536
            licences=$((licences + 1))
        fi
        [[ $max == "$want" ]] || return 1
    done <"$D/calls"
    ((fonts > 0 && licences > 0))
}
n=$((n + 1))
if args_ok; then echo "ok   each download ignores ~/.curlrc, and is limited in time and size"; else echo "FAIL each download ignores ~/.curlrc, and is limited in time and size"; bad=1; fi

echo "## The manifest"
fresh; manifest 's/^\(source  google-fonts .*\)[0-9a-f]\{40\}$/\1main/'; expect "a branch, not a commit" 2 "not a full commit SHA: main"
fresh; manifest 's|https://raw.githubusercontent.com/google/fonts|https://example.com/fonts|'; expect "another host" 2 "not a GitHub raw-file address"
fresh; manifest '/Anton-Regular/s/ OFL-1.1 / Freeware /'; expect "an unknown licence" 2 "unknown licence Freeware"
fresh; manifest '/Anton-Regular/s/ [0-9a-f]\{64\} / - /'; expect "no checksum" 2 "not a SHA-256"
fresh; manifest '/Anton-Regular/s/ OFL-1.1 [0-9]* / OFL-1.1 many /'; expect "no size" 2 "not a size"
fresh; manifest '/Anton-Regular/s|ofl/anton|../anton|'; expect "a path out of the repository" 2 "not a plain path"
fresh; manifest '/Anton-Regular/s/ Anton$//'; expect "no family" 2 "not a 'font SOURCE"
fresh; manifest '/Anton-Regular/{p}'; expect "listed twice" 2 "listed twice"
fresh; manifest '/^font/d'; expect "no fonts" 2 "lists no fonts"
fresh; rm "$D/fonts.txt"; expect "no manifest" 2 "not found"

echo "## install.sh"
fresh; installer 'EXTRA=https://raw.githubusercontent.com/x/y/main/z.ttf'; expect "a font address of its own" 1 "FAIL install.sh has a font address of its own"
fresh; installer 'EXTRA=https://example.com/z.otf'; expect "on any host" 1 "FAIL install.sh has a font address of its own"
fresh; installer '# see https://example.com/z.ttf'; expect "not in a comment" 0 "All right"
fresh; installer 'curl -o /tmp/x https://example.com'; expect "another curl" 1 "should have one download command"
fresh; installer 'wget -q https://example.com'; expect "a wget" 1 "should have one download command"
fresh; sed -i 's|^FONTS=.*|FONTS="$SRC_DIR/other.txt"|' "$D/install.sh"; expect "another manifest" 2 "no longer reads fonts.txt"

echo "## Families"
fresh; qml 'Text { font.family: "Comic Neue" }'; expect "a font nothing provides" 1 "FAIL the shell names the font Comic Neue"
fresh; qml 'QtObject { property string display: "Comic Neue" }'; expect "under a theme's name for it" 1 "names the font Comic Neue"
fresh; qml '// font.family: "Comic Neue"'; expect "not in a comment" 0 "All right"
fresh; qml 'Text { font.family: "Anton" }'; expect "one that's listed is fine" 0 "All right"
fresh; manifest '/Anton-Regular/d'; expect "a font the shell uses, dropped from the manifest" 1 "names the font Anton,"
fresh; sed -i '/^pkg  base  noto-fonts /d' "$D/dependencies.txt"; expect "a package dropped that brings one" 1 "Noto Sans should come with noto-fonts"
fresh; printf 'font google-fonts OFL-1.1 1 %064d - ofl/x/X.ttf KogniGear\n' 0 >>"$D/fonts.txt"; expect "a known gap that's provided now" 1 "KogniGear is listed as a known gap, but it's provided"
fresh; find "$D" -name '*.qml' -exec sed -i 's/KogniGear/Anton/g' {} +; expect "a known gap nothing names now" 1 "KogniGear is listed as a known gap, but the shell doesn't name it"
fresh; find "$D" -name '*.qml' -delete; expect "no QML to read" 2 "found only"

echo "## Downloads"
fresh; echo "Anton-Regular wrong" >"$D/bad"; expect "a font that's changed: what it is, and what's listed" 1 "FAIL Anton-Regular.ttf is 12 bytes, [0-9a-f]{64}; listed as" --download
fresh; echo "Anton-Regular fail" >"$D/bad"; expect "a font that's gone: couldn't check" 2 "Anton-Regular.ttf didn't download" --download
for how in toobig long; do
    fresh; echo "Anton-Regular $how" >"$D/bad"; expect "a font larger than listed ($how)" 1 "FAIL Anton-Regular.ttf is more than the [0-9]+ bytes listed" --download
    fresh; echo "anton/OFL.txt $how" >"$D/bad"; expect "a licence file too large to be one ($how)" 1 "listed as OFL-1.1, but .*anton/OFL.txt is more than 65536 bytes" --download
done
fresh; echo "anton/OFL.txt licence" >"$D/bad"; expect "a licence that's changed" 1 "listed as OFL-1.1, but .*anton/OFL.txt is unknown" --download
fresh; echo "anton/OFL.txt fail" >"$D/bad"; expect "a licence file that's gone: couldn't check" 2 "anton/OFL.txt didn't download" --download
fresh; echo "material-design-icons/10ecc14790612ca8fd164e3f4ffe9c16fc50d5b7/LICENSE licence" >"$D/bad"; sed -i 's/^source  material-symbols  \(\S*\)  .*/source  material-symbols  \1  10ecc14790612ca8fd164e3f4ffe9c16fc50d5b7/' "$D/fonts.txt"
expect "the icons' too" 1 "MaterialSymbolsRounded.ttf is listed as Apache-2.0, but .* is unknown" --download
fresh; manifest '/SpecialElite/s/ Apache-2.0 / OFL-1.1 /'; echo "specialelite/OFL.txt fail" >"$D/bad"; expect "the wrong licence listed" 2 "specialelite/OFL.txt didn't download" --download
fresh; sed -i 's/ Anton$/ Antoine/' "$D/families"; expect "another family inside" 1 "FAIL Anton-Regular.ttf isn't of the family Anton: Antoine" --download
fresh; CHECK_PATH=$BASE expect "no curl" 2 "curl is not installed" --download

echo
if ((bad)); then echo "$n checks: some FAILED"; exit 1; fi
echo "$n checks: all passed"
