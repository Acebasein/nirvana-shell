#!/usr/bin/env bash
# Tests for check-packages.sh, with a mock pacman, mock AUR answers and
# altered copies of the dependency manifest and install.sh. Nothing is installed or fetched, and nothing
# outside a temporary folder is changed. Exits nonzero if any check fails.
#
#     .github/scripts/check-packages.test.sh
set -u
HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
CHECK=$HERE/check-packages.sh
INSTALLER=$HERE/../../quickshell/install.sh
MANIFEST=$HERE/../../quickshell/dependencies.txt
W=$(mktemp -d)
trap 'rm -rf -- "$W"' EXIT
n=0 bad=0

# Only these tools, so a real pacman, curl or AUR is never reached.
BASE=$W/base
mkdir "$BASE"
for c in bash env awk grep sed sort comm tr wc head tail cut paste mktemp rm cat jq; do
    # The system's own, not a wrapper earlier on PATH.
    p=
    for d in /usr/bin /bin; do [[ -x $d/$c ]] && { p=$d/$c; break; }; done
    [[ -n $p ]] || p=$(type -P "$c") || { echo "the tests need $c"; exit 2; }
    ln -s "$p" "$BASE/$c"
done
M=$W/mock
mkdir "$M"
D=$W/data

# The packages the manifest names today, for the mock databases.
REQ=$(awk '$1 == "pkg" && $4 == "official" { print $3 }' "$MANIFEST")
OPT=$(awk '$1 == "pkg" && $4 == "aur" { print $3 }' "$MANIFEST" | paste -sd ' ')
[[ -n $REQ && -n $OPT ]] || { echo "the tests need the manifest's packages"; exit 2; }

cat >"$M/pacman" <<EOF
#!/usr/bin/env bash
case \$1 in
    -Slq) [[ -e $D/pacman-fails ]] && { echo "error: could not open database" >&2; exit 1; }; cat "$D/\$2" ;;
    -Sddp) p=\${!#}; grep -x "\$p .*" "$D/provides" 2>/dev/null | cut -d' ' -f2 | grep . || { echo "error: target not found: \$p" >&2; exit 1; } ;;
    *) echo "unexpected pacman \$*" >&2; exit 99 ;;
esac
EOF
# The AUR: $D/aur.raw as it is, or a good answer about the names in $D/aur.
cat >"$M/curl" <<EOF
#!/usr/bin/env bash
[[ -e $D/aur-down ]] && { echo "curl: (6) Could not resolve host: aur.archlinux.org" >&2; exit 6; }
[[ -e $D/aur.raw ]] && { cat "$D/aur.raw"; exit 0; }
asked=(); for a in "\$@"; do [[ \$a == 'arg[]='* ]] && asked+=("\${a#'arg[]='}"); done
printf '%s\n' "\${asked[@]}" | grep -xFf "$D/aur" | jq -R '{Name: ., Maintainer: "someone", OutOfDate: null}' |
    jq -s '{version: 5, type: "multiinfo", resultcount: length, results: .}'
EOF
chmod 755 "$M/pacman" "$M/curl"

# A fresh, good world: every required package official, every optional one
# in the AUR only, and an unaltered copy of install.sh.
fresh() {
    rm -rf "$D"
    mkdir "$D"
    printf 'pacman\nbash\n' >"$D/core"
    { echo "$REQ"; seq -f 'filler%g' 1000; } >"$D/extra"
    printf '%s\n' $OPT >"$D/aur"
    : >"$D/provides"
    cp "$INSTALLER" "$D/install.sh"
    cp "$MANIFEST" "$D/dependencies.txt"
}
drop() { grep -vxF -- "$2" "$D/$1" >"$D/$1.new"; mv "$D/$1.new" "$D/$1"; }
aur_says() { printf '%s\n' "$1" >"$D/aur.raw"; }
# A good answer about the optional packages, then changed by a jq filter.
aur_changed() {
    printf '%s\n' $OPT | jq -R '{Name: ., Maintainer: "someone", OutOfDate: null}' |
        jq -s '{version: 5, type: "multiinfo", resultcount: length, results: .}' | jq -c "$1" >"$D/aur.raw"
}
# The installer with a line added at its top level, or next to its install
# command; the manifest with a line added.
add_line() { sed -i "/^MANIFEST=/a $1" "$D/install.sh"; }
in_function() { sed -i "/^            sudo pacman -S --needed/i $1" "$D/install.sh"; }
manifest() { printf '%s\n' "$1" >>"$D/dependencies.txt"; }

# expect NAME CODE PATTERN: the check exits CODE, with PATTERN in its output.
expect() {
    n=$((n + 1))
    local out code
    out=$(env -i PATH="${CHECK_PATH:-$M:$BASE}" bash "$CHECK" "$D/dependencies.txt" "$D/install.sh" 2>&1)
    code=$?
    if [[ $code == "$2" ]] && grep -qE -- "$3" <<<"$out" &&
        { [[ $2 == 0 ]] || ! grep -q "All packages found" <<<"$out"; } &&
        { [[ $2 != 2 ]] || ! grep -qE '^(ok|FAIL) ' <<<"$out"; }; then
        echo "ok   $1"
    else
        echo "FAIL $1 (exit $code, wanted $2 and /$3/)"
        sed 's/^/     | /' <<<"$out" | tail -n 8
        bad=1
    fi
}

echo "## Results"
fresh; expect "all where they should be" 0 "All packages found"
fresh; expect "names each package's repository" 0 "^ok   hyprland \(extra\)$"
fresh; drop extra matugen; expect "required, nowhere: missing" 1 "FAIL matugen is in neither"
fresh; drop extra matugen; echo matugen >>"$D/aur"; expect "required, AUR only: missing" 1 "FAIL matugen is only in the AUR"
fresh; drop extra kitty; echo "kitty extra/kitty-terminal" >"$D/provides"; expect "required, provided by another: found" 0 "ok   kitty \(provided by extra/kitty-terminal\)"
fresh; drop extra kitty; echo "kitty other/kitty" >"$D/provides"; expect "required, provided outside core and extra: missing" 1 "FAIL kitty"
fresh; echo yay >>"$D/extra"; expect "optional, now official: reclassify" 1 "FAIL yay is now in an official repository"
fresh; drop aur paru; expect "optional, not in the AUR: missing" 1 "FAIL paru is not in the AUR"
fresh; aur_changed '.results |= map(if .Name == "paru" then .Maintainer = null else . end | if .Name == "yay" then .OutOfDate = 1700000000 else . end)'
expect "orphaned and out-of-date AUR packages are noted" 0 "ok   paru \(AUR; orphaned\)"
expect "out of date noted too" 0 "ok   yay \(AUR; flagged out of date\)"

echo "## Databases: couldn't check"
fresh; touch "$D/pacman-fails"; expect "a database pacman can't read" 2 "can't read the core database"
fresh; : >"$D/core"; expect "an empty core database" 2 "core database is empty"
fresh; printf '%s\n' $REQ >"$D/extra"; expect "an incomplete extra database" 2 "extra database is empty or incomplete"
fresh; CHECK_PATH=$BASE expect "no pacman" 2 "pacman is not installed"

echo "## The AUR's answer: couldn't check"
fresh; touch "$D/aur-down"; expect "no answer" 2 "the AUR didn't answer"
fresh; aur_says '<html>Service unavailable</html>'; expect "not JSON" 2 "isn't JSON"
fresh; aur_says '{"version":5,"type":"error","resultcount":0,"results":[],"error":"Too many package results."}'; expect "an error answer" 2 "is an error"
fresh; aur_says '[]'; expect "not an object" 2 "is an error"
fresh; aur_changed '.version = 4'; expect "another API version" 2 "isn't a version 5 multiinfo"
fresh; aur_changed '.type = "search"'; expect "another answer type" 2 "isn't a version 5 multiinfo"
fresh; aur_changed '.resultcount = 9'; expect "result count larger than the results" 2 "count that doesn't match"
fresh; aur_changed '.resultcount = 1'; expect "result count smaller than the results" 2 "count that doesn't match"
fresh; aur_changed 'del(.resultcount)'; expect "no result count" 2 "count that doesn't match"
fresh; aur_changed '.results = {} | .resultcount = 0'; expect "results not a list" 2 "count that doesn't match"
fresh; aur_changed '.results[0] |= del(.Name)'; expect "a result without a name" 2 "results without a package name"
fresh; aur_changed '.results[0].Name = ""'; expect "a result with an empty name" 2 "results without a package name"
fresh; aur_changed '.results[0].Name = 7'; expect "a result whose name isn't text" 2 "results without a package name"
fresh; aur_changed '.results += ["yay"] | .resultcount += 1'; expect "a result that isn't an object" 2 "results without a package name"
fresh; aur_changed '.results += [.results[0]] | .resultcount += 1'; expect "a package named twice" 2 "more than once"
fresh; aur_changed '.results[0].Name = "yay\nrofi"'; expect "a name with a newline inside" 2 "isn't a package name"
fresh; aur_changed '.results |= (map(select(.Name != "paru")) | map(if .Name == "yay" then .Name = "yay\nparu" else . end)) | .resultcount = (.results | length)'
expect "a newline hiding two names both asked for" 2 "isn't a package name"
fresh; aur_changed '.results[0].Name = "yay\n"'; expect "a name ending in a newline" 2 "isn't a package name"
fresh; aur_changed '.results[0].Name = "yay paru"'; expect "a name with a space" 2 "isn't a package name"
fresh; aur_changed '.results[0].Name = "Yay"'; expect "a name with capitals" 2 "isn't a package name"
fresh; aur_changed '.results += [{Name: "something-else"}] | .resultcount += 1'; expect "a package that wasn't asked for" 2 "weren't asked for \(something-else\)"

echo "## The manifest: the installer's rules"
fresh; manifest '# a comment, and a blank line'; manifest ''; expect "comments and blank lines are fine" 0 "All packages found"
fresh; manifest 'pkg base rofi official'; expect "a new official package is checked too" 1 "FAIL rofi is in neither"
fresh; manifest 'pkg base nonsense'; expect "a line too short" 2 "not a 'pkg GROUP NAME SOURCE' line"
fresh; manifest 'pkg base rofi official extra-field'; expect "a line too long" 2 "not a 'pkg GROUP NAME SOURCE' line"
fresh; manifest 'package base rofi official'; expect "another kind of line" 2 "not a 'pkg GROUP NAME SOURCE' line"
fresh; manifest 'pkg desktop rofi official'; expect "an unknown group" 2 "unknown group desktop"
fresh; manifest 'pkg base Rofi official'; expect "not a package name" 2 "not a package name: Rofi"
fresh; manifest 'pkg base rofi flatpak'; expect "an unknown source" 2 "unknown source flatpak"
fresh; manifest 'pkg base rofi-git aur'; expect "an AUR package outside optional" 2 "only optional packages may come from the AUR"
fresh; manifest 'pkg extras kitty official'; expect "a package listed twice" 2 "kitty is listed twice"
fresh; : >"$D/dependencies.txt"; expect "an empty manifest" 2 "lists no official packages"
fresh; rm "$D/dependencies.txt"; expect "no manifest" 2 "not found"

echo "## install.sh: installs only from the manifest, fail closed"
fresh; expect "comments don't count" 0 "All packages found"
fresh; add_line '# sudo pacman -S something-commented-out'; expect "a commented-out install doesn't count" 0 "All packages found"
fresh; add_line 'FONT_PKGS=(ttf-something)'; expect "a package list of its own" 2 "a package list of its own \(FONT_PKGS\)"
fresh; add_line 'PACMAN_PKGS+=(rofi)'; expect "an addition to a list of its own" 2 "a package list of its own \(PACMAN_PKGS\)"
fresh; add_line 'MISSING_PKGS=(rofi)'; expect "its missing list set to anything else" 2 "a package list of its own \(MISSING_PKGS\)"
fresh; add_line 'MISSING_PKGS+=(rofi)'; expect "or added to" 2 "a package list of its own \(MISSING_PKGS\)"
fresh; sed -i 's|^MANIFEST="\$SRC_DIR/dependencies.txt"|MANIFEST="$SRC_DIR/deps.txt"|' "$D/install.sh"; expect "another manifest" 2 "no longer reads dependencies.txt"
fresh; sed -i 's|^            local pkgs=("\${MISSING_PKGS\[@\]}")|            local pkgs=("${MISSING_PKGS[@]}" rofi)|' "$D/install.sh"; expect "a package added to its list" 2 "build its install list once"
fresh; in_function '            local pkgs=("${MISSING_PKGS[@]}")'; expect "its list built twice" 2 "build its install list once"
fresh; in_function '    sudo pacman -S --needed rofi'; expect "a second pacman install" 2 "exactly one command"
fresh; add_line 'sudo pacman -S --needed rofi'; expect "a pacman install elsewhere" 2 "exactly one command"
fresh; in_function '    pacman --sync rofi'; expect "pacman --sync" 2 "exactly one command"
fresh; in_function '    yay -S rofi-git'; expect "an AUR helper install" 2 "exactly one command"
fresh; in_function '    paru -S rofi-git'; expect "paru too" 2 "exactly one command"
fresh; in_function '    sudo pacman -U ./rofi.pkg.tar.zst'; expect "pacman -U" 2 "exactly one command"
fresh; in_function '    (cd rofi && makepkg -si)'; expect "makepkg" 2 "exactly one command"
fresh; sed -i 's/^            sudo pacman -S --needed "${pkgs\[@\]}"/            sudo pacman -S "${pkgs[@]}"/' "$D/install.sh"; expect "the install command changed" 2 "exactly one command"
# The install command must be exactly the expected one, alone on its line.
cmd() { sed -i "s/^\(            \)sudo pacman -S --needed \"\${pkgs\[@\]}\" || rc=\$?\$/\1$1 || rc=\$?/" "$D/install.sh"; grep -qF -- "$2" "$D/install.sh" || echo "     (fixture didn't change)"; }
fresh; cmd 'sudo pacman -S --needed "${pkgs[@]}" rofi' rofi; expect "a package appended to the install command" 2 "exactly one command"
fresh; cmd 'sudo pacman -S --needed "${pkgs[@]}"; yay -S rofi-git' rofi-git; expect "a second install on the same line (;)" 2 "exactly one command"
fresh; cmd 'sudo pacman -S --needed "${pkgs[@]}" \&\& sudo pacman -S rofi' '&& sudo'; expect "a second install on the same line (&&)" 2 "exactly one command"
fresh; cmd 'sudo pacman --needed -S "${pkgs[@]}"' '--needed -S'; expect "the install command with options reordered" 2 "exactly one command"
fresh; cmd 'sudo pacman -S --needed --noconfirm "${pkgs[@]}"' noconfirm; expect "the install command with an option added" 2 "exactly one command"
fresh; in_function '    sudo pacman --needed -S rofi'; expect "a second install with options reordered" 2 "exactly one command"
fresh; in_function '    sudo pacman --noconfirm --sync rofi'; expect "a second install with --sync later on" 2 "exactly one command"
fresh; in_function '    sudo pacman "-S" rofi'; expect "a second install with a quoted option" 2 "exactly one command"
fresh; in_function '    sudo pacman -Syu rofi'; expect "a second install with -Syu" 2 "exactly one command"
fresh; in_function '    printf "%s\\n" rofi | sudo pacman -S -'; expect "a second install reading names from stdin" 2 "exactly one command"
fresh; in_function '    pacman -Sp --print-format %n rofi'; expect "a print-only -Sp isn't an install" 0 "All packages found"
fresh; in_function '    pacman -Sp rofi; pacman -S rofi'; expect "but an install beside it is" 2 "exactly one command"
fresh; in_function '    pacman -Syu'; expect "a full upgrade isn't left to the installer either" 2 "exactly one command"
fresh; in_function '    echo "run sudo pacman -Syu first"'; expect "a message naming an upgrade stops it too (reword it)" 2 "exactly one command"

echo
if ((bad)); then echo "$n checks: some FAILED"; exit 1; fi
echo "$n checks: all passed"
