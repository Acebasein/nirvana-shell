#!/usr/bin/env bash
# Tests for install.sh: each case runs the real installer, on a copy of the
# repo, in a temporary home, with mock package tools (pacman, sudo,
# checkupdates, curl, fc-list, and python3's venv and pip) that log every
# call. Its PATH holds only those mocks and the ordinary tools it needs, so no
# real package operation can run. Nothing outside its temporary folder is read
# from or written to, but the repo it copies.
#
#     quickshell/tests/installer.sh            (as yourself, not root)
#
# Exits 0 if all pass, 1 if any fail, 2 if it can't run here.
set -u
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
[[ $EUID -ne 0 ]] || { echo "run these as yourself: the installer refuses root" >&2; exit 2; }
W=$(mktemp -d) || exit 2
trap 'chmod -R u+rwX -- "$W" 2>/dev/null; rm -rf -- "$W"' EXIT
n=0 bad=0
ok() { n=$((n + 1)); echo "ok   $*"; }
fail() { n=$((n + 1)); bad=1; echo "FAIL $*"; }
check() { local name=$1; shift; if "$@"; then ok "$name"; else fail "$name"; fi; }

# ── Tools ────────────────────────────────────────────────────────────────────
BASE=$W/base
mkdir "$BASE"
for c in bash sh env cat cp mv rm mkdir rmdir ln readlink realpath stat sha256sum cut tr od sort find grep \
    sed head tail wc date mktemp chmod touch sync flock comm sleep kill git xargs basename dirname id cmp \
    diff awk tee printf true false uname nproc; do
    p=
    for d in /usr/bin /bin; do [[ -x $d/$c ]] && { p=$d/$c; break; }; done
    [[ -n $p ]] || p=$(type -P "$c") || { echo "the tests need $c" >&2; exit 2; }
    ln -s "$p" "$BASE/$c"
done
PY=$(type -P python3) || { echo "the tests need python3" >&2; exit 2; }
for c in pacman sudo checkupdates curl yay paru pip; do
    [[ -e $BASE/$c ]] && { echo "$c must not be among the real tools" >&2; exit 2; }
done

M=$W/mock      # the mocks; their data and log are in $MD
MD=$W/mockdata
mkdir "$M"
cat >"$M/pacman" <<'EOF'
#!/usr/bin/env bash
# Mock pacman. Data in $MD: installed (names), localdb and freshdb (name
# version), pacman-fails. Anything that would sync or upgrade is refused.
printf 'pacman %s\n' "$*" >>"$MD/calls"
case "$1" in
    -T)
        shift; [[ $1 == -- ]] && shift
        miss=0
        for p; do grep -qxF -- "$p" "$MD/installed" || { echo "$p"; miss=1; }; done
        ((miss)) && exit 127; exit 0 ;;
    -Sp | --dbpath)
        db=$MD/localdb
        if [[ $1 == --dbpath ]]; then db=$2/versions; shift 2; fi
        [[ $1 == -Sp ]] || { echo "mock pacman: unexpected $*" >&2; exit 99; }
        shift 3; [[ $1 == -- ]] && shift
        for p; do
            v=$(awk -v p="$p" '$1 == p { print $2 }' "$db")
            [[ -n $v ]] || { echo "error: target not found: $p" >&2; exit 1; }
            echo "extra/$p $v"
        done ;;
    -S)
        [[ $2 == --needed ]] || { echo "FORBIDDEN pacman $*" >>"$MD/calls"; exit 99; }
        shift 2
        [[ -e $MD/pacman-fails ]] && exit 1
        printf '%s\n' "$@" >>"$MD/installed"; exit 0 ;;
    *) echo "FORBIDDEN pacman $*" >>"$MD/calls"; exit 99 ;;
esac
EOF
cat >"$M/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"$MD/calls"
[[ $1 == pacman && $2 == -S && $3 == --needed ]] || { echo "FORBIDDEN sudo $*" >>"$MD/calls"; exit 99; }
exec "$(dirname "$0")/pacman" "${@:2}"
EOF
cat >"$M/checkupdates" <<'EOF'
#!/usr/bin/env bash
printf 'checkupdates %s\n' "$*" >>"$MD/calls"
mode=$(cat "$MD/checkupdates" 2>/dev/null || echo none)
case $mode in
    none | nodb) ;;
    pending) echo "mesa 1.0-1 -> 1.1-1"; exit 0 ;;
    fail) echo "==> ERROR: Cannot fetch updates" >&2; exit 1 ;;
    noisy-none) echo "mesa 1.0-1 -> 1.1-1"; echo "==> ERROR: Cannot fetch updates" >&2; exit 2 ;;
    quiet-pending) exit 0 ;;
esac
db=${CHECKUPDATES_DB:?}
mkdir -p "$db/sync"
[[ $mode == nodb ]] || : >"$db/sync/core.db"
cp "$MD/freshdb" "$db/versions"
exit 2
EOF
cat >"$M/curl" <<'EOF'
#!/usr/bin/env bash
# Mock curl: gives "font bytes of NAME", NAME the last part of the URL. The
# lines of $MD/curl-bad say what to do instead for a NAME: fail (nothing),
# partial (some of it, then fail), wrong (the same size, other bytes), short,
# long, or page (another page, as a redirect not followed would give).
printf 'curl %s\n' "$*" >>"$MD/calls"
out= url=
while (($#)); do case $1 in -o) out=$2; shift ;; --) url=$2; shift ;; esac; shift; done
name=${url##*/}
[[ -e $MD/curl-fails ]] && exit 22
bad=$(awk -v n="$name" '$1 == n { print $2 }' "$MD/curl-bad" 2>/dev/null)
case $bad in
    fail) echo "curl: (6) Could not resolve host" >&2; exit 6 ;;
    partial) printf 'font by' >"$out"; echo "curl: (18) transfer closed" >&2; exit 18 ;;
    wrong) printf 'FONT bytes of %s\n' "$name" >"$out" ;;
    short) printf 'font bytes' >"$out" ;;
    long) printf 'font bytes of %s\nand more\n' "$name" >"$out" ;;
    page) printf '<html>302</html>\n' >"$out" ;;
    *) printf 'font bytes of %s\n' "$name" >"$out" ;;
esac
EOF
cat >"$M/fc-list" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
cat >"$M/fc-cache" <<'EOF'
#!/usr/bin/env bash
printf 'fc-cache %s\n' "$*" >>"$MD/calls"
EOF
cat >"$M/python3" <<EOF
#!/usr/bin/env bash
# Mock python3: venvs and pip are logged; scripts run for real.
if [[ \$1 == -m && \$2 == venv ]]; then
    printf 'python3 %s\n' "\$*" >>"\$MD/calls"
    d=\${!#}; mkdir -p "\$d/bin" && printf '#!/usr/bin/env bash\nprintf "pip %%s\\\\n" "\$*" >>"\$MD/calls"\n' >"\$d/bin/pip" && chmod 755 "\$d/bin/pip"
    exit
fi
exec "$PY" "\$@"
EOF
chmod 755 "$M"/*
PATH_T=$M:$BASE

# ── The repo copy ────────────────────────────────────────────────────────────
TPL=$W/tpl
mkdir -p "$TPL/repo"
for d in quickshell dotfiles-defaults hypr niri matugen; do
    [[ -e $ROOT/$d ]] && cp -a "$ROOT/$d" "$TPL/repo/"
done
rm -rf "$TPL/repo/quickshell/.git"
rm -f "$TPL/repo/quickshell/ipc-commands.json"
# The font manifest, with the sizes and checksums of what the mock curl gives.
while IFS= read -r line; do
    if [[ $line == font\ * ]]; then
        read -r _ src lic _ _ file path family <<<"$line"
        name=${path##*/}; name=${name//\[/%5B}; name=${name//\]/%5D}
        printf 'font bytes of %s\n' "$name" >"$W/font"
        line="font $src $lic $(stat -c %s "$W/font") $(sha256sum "$W/font" | cut -d' ' -f1) $file $path $family"
    fi
    printf '%s\n' "$line"
done <"$ROOT/quickshell/fonts.txt" >"$TPL/repo/quickshell/fonts.txt"
(
    cd "$TPL/repo" && git init -q -b main && git add -A &&
        git -c user.name=t -c user.email=t@t commit -qm "repo" >/dev/null
) || { echo "couldn't make the repo copy" >&2; exit 2; }

H=$W/home # each case's home
REPO=$H/nirvana-shell
INST=$REPO/quickshell/install.sh
STATE=$H/.local/state/nirvana-shell
BK=$STATE/backups
ALL_PKGS=$(awk '$1 == "pkg" && $2 != "optional" { print $3 }' "$ROOT/quickshell/dependencies.txt")

# fresh [installed|bare]: a new home with the repo in it; by default every
# package is installed already.
fresh() {
    chmod -R u+rwX -- "$H" 2>/dev/null
    rm -rf -- "$H" "$MD"
    mkdir -p "$H" "$MD"
    cp -a "$TPL/repo" "$REPO"
    : >"$MD/calls"
    if [[ ${1-installed} == installed ]]; then printf '%s\n' $ALL_PKGS >"$MD/installed"; else : >"$MD/installed"; fi
    printf '%s 1.0-1\n' $ALL_PKGS >"$MD/localdb"
    cp "$MD/localdb" "$MD/freshdb"
}
# inst [ARGS...]: run the installer; its output in $OUT, exit status in $CODE.
# Input comes from $IN (default: nothing).
inst() {
    OUT=$(cd "$H" && env -i HOME="$H" PATH="$PATH_T" MD="$MD" LANG=C ${XENV-} \
        bash "$INST" "$@" 2>&1 <<<"${IN-}")
    CODE=$?
}
# Everything in the home: paths, types, modes, sizes, times, link targets, contents.
fp() {
    (cd "$H" && find . -printf '%p %y %m %s %T@ %l\n' | LC_ALL=C sort &&
        find . -type f -print0 | LC_ALL=C sort -z | xargs -0r sha256sum)
}
# The same, but for the installer's own state folder (made by any real run,
# for its lock) and folders' times (a restore can't keep those of the folders
# it removes things from). The restore ones (fp_r, fp_all_r) leave out folders'
# sizes too: on some file systems (tmpfs, Btrfs) those follow the number or
# names of the entries, and ~/.local, which keeps the backups, is one more.
fp_ns() { fp | grep -vE '^\. d |^\./\.local( d|/state)|  \./\.local/state/'; }
fp_r() {
    (cd "$H" && find . -path ./.local/state -prune -o -path ./nirvana-shell -prune -o -path ./.local -prune -o \
        -type d -printf '%p %y %m\n' -o -printf '%p %y %m %s %l\n' | LC_ALL=C sort
        find . \( -path ./.local/state -o -path ./nirvana-shell \) -prune -o -type f ! -type d -printf '%p %T@\n' | LC_ALL=C sort
        find . \( -path ./.local/state -o -path ./nirvana-shell \) -prune -o -type f -print0 | LC_ALL=C sort -z | xargs -0r sha256sum)
}
# unchanged FP: the home is as $before, by that measure (fp, fp_ns or fp_r);
# shows the difference if not.
unchanged() {
    local now
    now=$($1)
    [[ $now == "$before" ]] && return 0
    diff <(printf '%s\n' "$before") <(printf '%s\n' "$now") | head -n 8 | sed 's/^/     /'
    return 1
}
# The same as fp_r, but the repo included.
fp_all_r() {
    (cd "$H" && find . -path ./.local/state -prune -o -path ./.local -prune -o \
        -type d -printf '%p %y %m\n' -o -printf '%p %y %m %s %l\n' | LC_ALL=C sort
        find . -path ./.local/state -prune -o -type f -printf '%p %T@\n' | LC_ALL=C sort
        find . -path ./.local/state -prune -o -type f -print0 | LC_ALL=C sort -z | xargs -0r sha256sum)
}
# paused PATTERN ACTION ARGS...: run the installer answering y, but only once
# PATTERN is in its output, after running ACTION: a change made while it
# waits for you. Its output in $OUT, exit status in $CODE.
paused() {
    local pattern=$1 action=$2 i
    shift 2
    rm -f "$W/fifo" "$W/p.out" "$W/p.code"
    mkfifo "$W/fifo"
    (cd "$H" && env -i HOME="$H" PATH="$PATH_T" MD="$MD" LANG=C bash "$INST" "$@" <"$W/fifo" >"$W/p.out" 2>&1; echo $? >"$W/p.code") &
    exec 7>"$W/fifo"
    for ((i = 0; i < 300; i++)); do grep -q -- "$pattern" "$W/p.out" 2>/dev/null && break; sleep 0.1; done
    eval "$action"
    printf 'y\ny\ny\n' >&7
    exec 7>&-
    wait
    OUT=$(cat "$W/p.out"); CODE=$(cat "$W/p.code")
}
# stopped_at ID:PHASE ACTION ARGS...: run the installer until it stops itself
# there (NIRVANA_TEST_PAUSE), run ACTION, then let it go on.
stopped_at() {
    local at=$1 action=$2 pid i st
    shift 2
    (cd "$H" && exec env -i HOME="$H" PATH="$PATH_T" MD="$MD" LANG=C NIRVANA_TEST_PAUSE="$at" bash "$INST" "$@" >"$W/s.out" 2>&1 </dev/null) &
    pid=$!
    for ((i = 0; i < 300; i++)); do
        st=$(awk '{ print $3 }' "/proc/$pid/stat" 2>/dev/null) || break
        [[ $st == T ]] && break
        sleep 0.1
    done
    [[ $st == T ]] || echo "     (it never stopped at $at)"
    eval "$action"
    kill -CONT "$pid"
    wait "$pid"
    CODE=$?
    OUT=$(cat "$W/s.out")
}
# The step number a real run's plan gives a description (ERE). A real run
# makes ~/.local/state (for its lock) before planning, so it's made here too.
step_of() {
    mkdir -p "$H/.local/state"
    (cd "$H" && env -i HOME="$H" PATH="$PATH_T" MD="$MD" bash "$INST" --dry-run "$@" 2>&1) |
        grep -E "^ +[0-9]+\. $STEP" | head -n 1 | sed -E 's/^ +([0-9]+)\..*/\1/'
}
has() { grep -qE -- "$1" <<<"$OUT"; }
called() { grep -qE -- "$1" "$MD/calls"; }
runs() { find "$BK" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | LC_ALL=C sort; }
last_run() { runs | tail -n 1; }
meta() { stat -c '%F %i %a %s %Y' -- "$1"; }
show() { echo "     exit $CODE"; sed 's/^/     | /' <<<"$OUT" | tail -n 12; }
expect() { # NAME CODE PATTERN
    if [[ $CODE == "$2" ]] && has "$3"; then ok "$1"; else fail "$1 (wanted exit $2 and /$3/)"; show; fi
}
no_forbidden() { ! called FORBIDDEN; }
Y=(--yes --compositor both)

echo "## A new home"
fresh
before=$(fp)
inst --dry-run "${Y[@]}"
expect "a dry run shows the plan" 0 "The plan:"
check "a dry run changes nothing in the home, the repo included" eval 'unchanged fp'
check "a dry run runs nothing that changes or fetches" eval '! called "^(sudo|curl|fc-cache|checkupdates|python3)|^pacman -S " && no_forbidden'
inst "${Y[@]}"
expect "the install finishes" 0 "To undo it: .*--restore"
check "the config is linked to the checkout" eval '[[ -L $H/.config/quickshell && $(readlink "$H/.config/quickshell") == "$REPO/quickshell" ]]'
check "a new home gets the Hyprland starter" cmp -s "$REPO/dotfiles-defaults/hypr/hyprland.lua" "$H/.config/hypr/hyprland.lua"
check "a new home gets the niri starter" cmp -s "$REPO/dotfiles-defaults/niri/config.kdl" "$H/.config/niri/config.kdl"
check "the shell's key files are copied next to them" eval 'cmp -s "$REPO/hypr/quickshell.lua" "$H/.config/hypr/quickshell.lua" && cmp -s "$REPO/niri/quickshell.kdl" "$H/.config/niri/quickshell.kdl"'
check "matugen's config gets [config] and both templates" eval 'grep -qx "\[config\]" "$H/.config/matugen/config.toml" && grep -qx "\[templates.quickshell\]" "$H/.config/matugen/config.toml" && grep -qx "\[templates.niri\]" "$H/.config/matugen/config.toml"'
check "setwall is linked" eval '[[ $(readlink "$H/.local/bin/setwall") == "$H/.config/quickshell/scripts/setwall" ]]'
check "state files are made from defaults/, lyrics.json private" eval '[[ -f $REPO/quickshell/barlayout.conf && $(stat -c %a "$REPO/quickshell/lyrics.json") == 600 ]]'
check "every package installed already: no pacman install, no update check" eval '! called "^(sudo|checkupdates)" && no_forbidden'
check "one backup folder, private, with a complete journal" eval '[[ $(runs | wc -l) == 1 && $(stat -c %a "$(last_run)") == 700 && $(stat -c %a "$STATE") == 700 && $(tail -n 1 "$(last_run)/journal.tsv") == complete ]]'
check "its journal says the installer's revision and checksum" eval 'grep -qP "^#installer\t[0-9a-f]+\t[0-9a-f]{64}$" "$(last_run)/journal.tsv"'
check "and how to restore, packages and git excepted" eval 'grep -q -- "--restore" "$(last_run)/RESTORE.txt" && grep -q "uninstall packages" "$(last_run)/RESTORE.txt"'
before=$(fp)
inst "${Y[@]}"
expect "a second run has nothing to do" 0 "Nothing to change"
check "seeding again changes nothing, and makes no backup folder" eval '[[ $(fp) == "$before" && $(runs | wc -l) == 1 ]]'

fresh
rm -rf "$W/outside"; mv "$REPO" "$W/outside"
before=$(fp); before_o=$( (cd "$W/outside" && find . -printf '%p %y %s %T@\n' | sort) )
OUT=$(cd "$H" && env -i HOME="$H" PATH="$PATH_T" MD="$MD" LANG=C bash "$W/outside/quickshell/install.sh" --yes --compositor hyprland 2>&1); CODE=$?
expect "a checkout outside the home is refused (review: restore couldn't undo it)" 1 "must be inside your home folder"
check "before changing anything, there or in the home" eval 'unchanged fp && [[ $( (cd "$W/outside" && find . -printf "%p %y %s %T@\n" | sort) ) == "$before_o" ]]'
fresh
mkdir -p "$W/linked-code"; mv "$REPO" "$W/linked-code/"; ln -s "$W/linked-code/nirvana-shell" "$REPO"
inst --yes --compositor hyprland
expect "a checkout reached through a symlink in the home is refused too" 1 "must be inside your home folder"



echo "## Existing configs are kept"
fresh
mkdir -p "$H/.config/hypr" "$H/.config/niri" "$H/elsewhere"
printf -- '-- mine\nrequire("quickshell")\n' >"$H/.config/hypr/hyprland.lua"
printf '// mine, no newline at the end' >"$H/elsewhere/config.kdl"
ln -s "$H/elsewhere/config.kdl" "$H/.config/niri/config.kdl"
chmod 640 "$H/.config/hypr/hyprland.lua"; chmod 600 "$H/elsewhere/config.kdl"
touch -d '2020-01-01' "$H/.config/hypr/hyprland.lua" "$H/elsewhere/config.kdl"
touch -h -d '2020-01-01' "$H/.config/niri/config.kdl"
cp -p "$H/.config/hypr/hyprland.lua" "$W/saved-hyprland.lua"; cp -p "$H/elsewhere/config.kdl" "$W/saved-config.kdl"
m_h=$(meta "$H/.config/hypr/hyprland.lua") m_l=$(stat -c '%F %Y' "$H/.config/niri/config.kdl") m_t=$(meta "$H/elsewhere/config.kdl")
inst "${Y[@]}"
expect "it installs around them" 0 "To undo it"
check "an existing hyprland.lua keeps its bytes and metadata" eval 'cmp -s "$H/.config/hypr/hyprland.lua" "$W/saved-hyprland.lua" && [[ $(meta "$H/.config/hypr/hyprland.lua") == "$m_h" ]]'
check "an existing config.kdl link is still the same link, to the same place" eval '[[ -L $H/.config/niri/config.kdl && $(readlink "$H/.config/niri/config.kdl") == "$H/elsewhere/config.kdl" && $(stat -c "%F %Y" "$H/.config/niri/config.kdl") == "$m_l" ]]'
check "what it points to keeps its bytes and metadata" eval 'cmp -s "$H/elsewhere/config.kdl" "$W/saved-config.kdl" && [[ $(meta "$H/elsewhere/config.kdl") == "$m_t" ]]'
check "the plan says what to do by hand for the linked config.kdl" eval 'has "config.kdl is a symlink or not a file, so it.s left alone; copy .*quickshell.kdl"'
exp=$( { echo ./hyprland.lua; echo ./quickshell.lua; (cd "$REPO/dotfiles-defaults/hypr" && find . -type f ! -name hyprland.lua); } | LC_ALL=C sort)
check "only the missing files are added beside them" eval '[[ $( (cd "$H/.config/hypr" && find . \( -type f -o -type l \)) | LC_ALL=C sort) == "$exp" ]]'

fresh
mkdir -p "$H/.config/hypr"
printf '# hyprlang\n' >"$H/.config/hypr/hyprland.conf"
touch -d '2020-01-01' "$H/.config/hypr/hyprland.conf"
cp -p "$H/.config/hypr/hyprland.conf" "$W/saved.conf"; m_c=$(meta "$H/.config/hypr/hyprland.conf")
inst --yes --compositor hyprland
check "no hyprland.lua beside an existing hyprland.conf (it would hide it)" eval '[[ ! -e $H/.config/hypr/hyprland.lua && ! -L $H/.config/hypr/hyprland.lua ]]'
check "the hyprland.conf keeps its bytes and metadata" eval 'cmp -s "$H/.config/hypr/hyprland.conf" "$W/saved.conf" && [[ $(meta "$H/.config/hypr/hyprland.conf") == "$m_c" ]]'
check "nothing of niri's when niri isn't set up" eval '[[ ! -e $H/.config/niri ]]'
fresh
inst --yes --compositor niri
check "nothing of Hyprland's when Hyprland isn't set up" eval '[[ ! -e $H/.config/hypr && -f $H/.config/niri/config.kdl ]]'

echo "## Existing files are changed only with a backup"
fresh
mkdir -p "$H/.config/hypr" "$H/.config/matugen"
printf -- '-- mine\n' >"$H/.config/hypr/hyprland.lua"
printf 'old\n' >"$H/.config/hypr/quickshell.lua"
printf '[config]\n' >"$H/.config/matugen/config.toml"
chmod 640 "$H/.config/hypr/hyprland.lua"
cp -p "$H/.config/hypr/hyprland.lua" "$W/orig-hyprland.lua"
inst --yes --compositor hyprland
r=$(last_run)
check "require(\"quickshell\") is added to hyprland.lua, once, mode kept" eval '[[ $(grep -c "require(\"quickshell\")" "$H/.config/hypr/hyprland.lua") == 1 && $(stat -c %a "$H/.config/hypr/hyprland.lua") == 640 ]]'
check "the original is in the backup, byte for byte, mode and time kept" eval 'f=$(grep -P "^intent\t[0-9]+\tappend\t$H/.config/hypr/hyprland.lua\t" "$r/journal.tsv" | cut -f7); cmp -s "$r/$f" "$W/orig-hyprland.lua" && [[ $(stat -c "%a %s %Y" "$r/$f") == "$(stat -c "%a %s %Y" "$W/orig-hyprland.lua")" ]]'
check "a different quickshell.lua is replaced, its old one kept in the backup" eval 'cmp -s "$REPO/hypr/quickshell.lua" "$H/.config/hypr/quickshell.lua" && grep -qP "^intent\t[0-9]+\treplace\t$H/.config/hypr/quickshell.lua\t" "$r/journal.tsv"'
check "matugen's config gets only the template, [config] being there" eval '[[ $(grep -c "^\[config\]" "$H/.config/matugen/config.toml") == 1 ]] && grep -q "templates.quickshell" "$H/.config/matugen/config.toml"'
check "no leftover temporary files" eval '[[ -z $(find "$H" -name ".*.nirvana-*" -print -quit) ]]'
check "every step journaled before and after" eval '[[ $(grep -c "^intent" "$r/journal.tsv") == $(grep -c "^done" "$r/journal.tsv") ]]'

echo "## Symlinks are never followed"
fresh
mkdir -p "$H/dots/hypr" "$H/.config"
printf -- '-- in my dotfiles\n' >"$H/dots/hypr/hyprland.lua"
ln -s "$H/dots/hypr" "$H/.config/hypr"
before_dots=$( (cd "$H/dots" && find . -printf '%p %y %m %s %T@\n' | sort; find . -type f -exec sha256sum {} +) )
inst --yes --compositor hyprland
check "nothing is written into a symlinked ~/.config/hypr" eval '[[ $( (cd "$H/dots" && find . -printf "%p %y %m %s %T@\n" | sort; find . -type f -exec sha256sum {} +) ) == "$before_dots" ]]'
check "the plan says so, with what to do by hand" eval 'has "\.config/hypr is a symlink"'
fresh
mkdir -p "$H/.config/hypr"
ln -s "$H/nowhere/hyprland.lua" "$H/.config/hypr/hyprland.lua"
inst --yes --compositor hyprland
check "a dangling hyprland.lua link stays as it is, and nothing appears where it points" eval '[[ -L $H/.config/hypr/hyprland.lua && $(readlink "$H/.config/hypr/hyprland.lua") == "$H/nowhere/hyprland.lua" && ! -e $H/nowhere ]]'
check "and the plan says so" eval 'has "hyprland.lua is a symlink to a missing file"'
fresh
mkdir -p "$H/.local/bin"
printf 'mine\n' >"$H/.local/bin/setwall"
inst --yes --compositor hyprland
check "a setwall of yours is left alone" eval '[[ ! -L $H/.local/bin/setwall && $(cat "$H/.local/bin/setwall") == mine ]] && has "setwall is there already"'
fresh
mkdir -p "$H/real-share" "$H/.local"
ln -s "$H/real-share" "$H/.local/share"
inst --yes --compositor hyprland
check "nothing is written through a symlinked ~/.local/share" eval '[[ -z $(ls -A "$H/real-share") ]]'
fresh
mkdir -p "$H/.config/matugen" "$H/dots"
printf '[config]\n' >"$H/dots/config.toml"
ln -s "$H/dots/config.toml" "$H/.config/matugen/config.toml"
inst --yes --compositor hyprland
check "a symlinked matugen config.toml is left alone, with the lines to add" eval '[[ $(cat "$H/dots/config.toml") == "[config]" ]] && has "config.toml is a symlink or not a file, so it.s left alone; add these to it yourself"'

fresh
mkdir -p "$H/dots-config"
ln -s "$H/dots-config" "$H/.config"
inst --yes --compositor hyprland
expect "a symlinked ~/.config stops it before anything" 1 "\.config is a symlink"
check "with nothing written into what it points to" eval '[[ -z $(ls -A "$H/dots-config") ]]'

echo "## Replacing ~/.config/quickshell"
fresh
mkdir -p "$H/.config/quickshell"
printf 'old shell\n' >"$H/.config/quickshell/shell.qml"
before=$(fp_ns)
inst --yes --compositor hyprland
expect "--yes alone doesn't replace an existing config" 1 "run again with --replace-existing"
check "and nothing was changed" eval 'unchanged fp_ns && [[ -z $(runs) ]]'
IN=$'y\nn\n' inst --compositor hyprland --github ""
expect "answering no to the replacement question" 1 "Cancelled"
check "changes nothing either" eval 'unchanged fp_ns'
inst --yes --replace-existing --compositor hyprland
expect "--yes --replace-existing replaces it" 0 "To undo it"
r=$(last_run)
check "the old config is in the backup, whole" eval '[[ $(cat "$r/moved/"*/shell.qml) == "old shell" ]]'
fresh
mkdir -p "$H/theirs" "$H/.config"
printf 'theirs\n' >"$H/theirs/shell.qml"
ln -s "$H/theirs" "$H/.config/quickshell"
before_t=$(sha256sum "$H/theirs/shell.qml")
IN=$'y\ny\n' inst --compositor hyprland --github ""
expect "a linked config is replaced when you say so twice" 0 "To undo it"
r=$(last_run)
check "only the link was moved: what it pointed to is untouched" eval '[[ $(sha256sum "$H/theirs/shell.qml") == "$before_t" && -L $(echo "$r"/moved/*) && $(readlink "$(echo "$r"/moved/*)") == "$H/theirs" ]]'
fresh
mkdir -p "$H/.config"
ln -s "$H/gone" "$H/.config/quickshell"
inst --yes --compositor hyprland
expect "a dangling link there counts as existing too" 1 "a symlink to .*gone, which is missing.*--replace-existing"

echo "## Packages"
fresh bare
before=$(fp_ns)
inst --dry-run "${Y[@]}"
check "a dry run lists the missing packages, and checks nothing online" eval 'has "install [0-9]+ packages with pacman" && ! called "^(checkupdates|sudo)"'
echo pending >"$MD/checkupdates"
inst "${Y[@]}"
expect "pending updates stop it" 1 "partial upgrade"
check "before anything changed, and without installing" eval 'unchanged fp_ns && [[ -z $(runs) ]] && ! called "^sudo"'
echo fail >"$MD/checkupdates"
inst "${Y[@]}"
expect "a failed update check stops it" 1 "couldn.t check for pending updates"
IN=$'y\n' inst --compositor both --github ""
expect "interactively too" 1 "couldn.t check for pending updates"
check "and changes nothing" eval 'unchanged fp_ns && ! called "^sudo"'
echo noisy-none >"$MD/checkupdates"
inst "${Y[@]}"
expect "exit 2 with an update and an error isn't 'no updates' (review finding)" 1 "couldn.t check for pending updates .*no updates with output"
echo quiet-pending >"$MD/checkupdates"
inst "${Y[@]}"
expect "exit 0 with no list isn't trusted either" 1 "couldn.t check for pending updates .*updates without a clean list"
check "neither installed anything" eval 'unchanged fp_ns && ! called "^sudo"'
echo nodb >"$MD/checkupdates"
inst "${Y[@]}"
expect "a check that gives no databases stops it" 1 "no package databases to compare"
echo none >"$MD/checkupdates"
sed -i 's/^\(qt6-5compat\) 1.0-1$/\1 0.9-1/' "$MD/localdb"
inst "${Y[@]}"
expect "stale local databases stop it, though nothing's pending" 1 "local package databases are out of date"
check "still with nothing changed" eval 'unchanged fp_ns && ! called "^sudo"'
cp "$MD/freshdb" "$MD/localdb"
rm -f "$MD/checkupdates"
mv "$M/checkupdates" "$W/cu"
inst "${Y[@]}"
expect "no checkupdates stops it" 1 "checkupdates \(pacman-contrib\) isn.t installed"
mv "$W/cu" "$M/checkupdates"
touch "$MD/pacman-fails"
inst "${Y[@]}"
expect "pacman failing (or declined) stops it before the config" 1 "pacman didn.t install"
check "with the config untouched" eval '[[ ! -e $H/.config/quickshell && ! -L $H/.config/quickshell ]]'
rm -f "$MD/pacman-fails"
check "(that run's journal says what it tried)" eval 'grep -qP "^done\t1\tfailed:1$" "$(last_run)/journal.tsv"'
mv "$(last_run)" "$W/done-run"
fresh bare
inst "${Y[@]}"
expect "with nothing pending and fresh databases, it installs" 0 "To undo it"
check "the missing packages, with pacman -S --needed, through sudo" eval 'called "^sudo pacman -S --needed qt6-5compat .*quickshell"'
check "never syncing nor upgrading" eval 'no_forbidden && ! grep -E "^pacman -S[a-z]*[yu]" "$MD/calls"'
fresh bare
inst --no-deps --yes --compositor hyprland
expect "--no-deps lists what's missing, installing nothing" 0 "not installed \(--no-deps\): qt6-5compat"
check "nothing checked or installed" eval '! called "^(sudo|checkupdates|curl)"'

echo "## Fonts"
F=$H/.local/share/fonts/quickshell-themes
NFONTS=$(grep -c '^font ' "$TPL/repo/quickshell/fonts.txt")
fonts_in() { find "$F" -mindepth 1 2>/dev/null | wc -l; }
# Every font in place is as the manifest says, mode 644, and nothing else is there.
fonts_right() {
    local src lic size sum file path rest c=0
    while read -r _ src lic size sum file path rest; do
        [[ $file == - ]] && file=${path##*/}
        [[ -f $F/$file && ! -L $F/$file && $(stat -c '%a %s' "$F/$file") == "644 $size" && $(sha256sum <"$F/$file") == "$sum  -" ]] || return 1
        c=$((c + 1))
    done < <(grep '^font ' "$REPO/quickshell/fonts.txt")
    ((c == NFONTS)) && [[ $(fonts_in) == "$NFONTS" ]]
}
fresh
cp "$ROOT/quickshell/fonts.txt" "$REPO/quickshell/fonts.txt"
inst --dry-run --yes --compositor hyprland
expect "the real font manifest is read, and the plan says how much it downloads" 0 "download $NFONTS fonts \([0-9]+ MB\) and check them all"
check "a dry run downloads nothing" eval '! called "^curl"'
fresh
inst --yes --compositor hyprland
expect "fonts install" 0 "To undo it"
r=$(last_run)
check "every one as the manifest says" fonts_right
check "from the pinned commits only, over https, following no redirects" eval '[[ $(grep -c "^curl " "$MD/calls") == "$NFONTS" ]] && ! grep "^curl " "$MD/calls" | grep -vE -- "--proto =https .* -- https://raw\.githubusercontent\.com/google/[a-z-]+/[0-9a-f]{40}/[^ ]+$" && ! grep -qE " (--location[a-z-]*|-[a-zA-Z]*L[a-zA-Z]*) " "$MD/calls"'
# Each call: -q first (so no ~/.curlrc), a limit on each try and on retrying,
# and that font's own size as the most it may be.
curl_args_ok() {
    local call name max
    while IFS= read -r call; do
        [[ $call == "curl -q "* && $call == *" --max-time "[1-9]* && $call == *" --retry-max-time "[1-9]* && $call == *" --speed-time "[1-9]* ]] || return 1
        name=${call##*/}; name=${name//%5B/[}; name=${name//%5D/]}
        max=${call#* --max-filesize }; max=${max%% *}
        [[ $max == "$(awk -v n="/$name" '$1 == "font" && substr($7, length($7) - length(n) + 1) == n { print $4 }' "$REPO/quickshell/fonts.txt")" ]] || return 1
    done < <(grep '^curl ' "$MD/calls")
}
check "each ignoring ~/.curlrc, limited in time and to the font's own size (review finding)" curl_args_ok
check "each journaled, and the cache refreshed" eval '[[ $(grep -cP "^intent\t[0-9]+\tfetch\t" "$r/journal.tsv") == "$NFONTS" ]] && called "^fc-cache"'
check "the downloads aren't kept in the backup folder" eval '[[ ! -e $r/fonts ]] && ! grep -rqs "^font bytes" "$r/new" "$r/files"'
inst --restore "$r" --yes
expect "the run restores without them" 0 "Restored"
check "removing the fonts, and the folders it made" eval '[[ ! -e $H/.local/share/fonts ]]'
inst --yes --compositor hyprland
rm "$F/Anton-Regular.ttf"
: >"$MD/calls"
inst --yes --compositor hyprland
check "a later run fetches only what's missing" eval '[[ $CODE == 0 && $(grep -c "^curl " "$MD/calls") == 1 ]] && fonts_right'

# One bad font among them all: none is installed, whatever's wrong with it.
for how in fail partial wrong short long page; do
    fresh
    echo "Rubik%5Bwght%5D.ttf $how" >"$MD/curl-bad" # one of the last
    inst --yes --compositor hyprland
    r=$(last_run)
    expect "one bad download ($how): it says so, and exits 1" 1 "No fonts were installed"
    check "names the font ($how)" eval 'has "Rubik\[wght\]\.ttf"'
    check "no font is installed, nor their folder made, nor a download kept ($how)" eval '[[ ! -e $H/.local/share/fonts && ! -e $r/fonts ]] && ! called "^fc-cache"'
    check "the rest is set up, and the run is complete ($how)" eval '[[ -L $H/.config/quickshell && -f $H/.config/hypr/hyprland.lua ]] && [[ $(tail -n 1 "$r/journal.tsv") == complete ]]'
done
rm "$MD/curl-bad"
inst --yes --compositor hyprland
expect "run again, it installs the fonts" 0 "To undo it"
check "all of them" fonts_right
inst --restore "$(last_run)" --yes
expect "that run restores" 0 "Restored"
inst --restore "$r" --yes
expect "and so does the one whose fonts failed" 0 "Restored"
fresh
touch "$MD/curl-fails"
inst --yes --compositor hyprland
check "with no network at all, it stops at the first, and sets up the rest" eval '[[ $CODE == 1 && $(grep -c "^curl " "$MD/calls") == 1 && -L $H/.config/quickshell ]]'

# Fonts of yours.
fresh
mkdir -p "$F" "$H/myfonts"
printf 'mine\n' >"$F/Anton-Regular.ttf"
printf 'linked\n' >"$H/myfonts/Cinzel.ttf"
ln -s "$H/myfonts/Cinzel.ttf" "$F/Cinzel[wght].ttf"
ln -s "$H/myfonts/nowhere.ttf" "$F/Michroma-Regular.ttf"
printf 'another\n' >"$F/My Own.ttf"
touch -d '2020-01-01' "$F/Anton-Regular.ttf" "$H/myfonts/Cinzel.ttf"
m_a=$(meta "$F/Anton-Regular.ttf") m_c=$(meta "$H/myfonts/Cinzel.ttf")
mine_kept() {
    [[ $(cat "$F/Anton-Regular.ttf") == mine && $(meta "$F/Anton-Regular.ttf") == "$m_a" && $(cat "$F/My Own.ttf") == another ]] &&
        [[ $(readlink "$F/Cinzel[wght].ttf") == "$H/myfonts/Cinzel.ttf" && $(cat "$H/myfonts/Cinzel.ttf") == linked && $(meta "$H/myfonts/Cinzel.ttf") == "$m_c" ]] &&
        [[ $(readlink "$F/Michroma-Regular.ttf") == "$H/myfonts/nowhere.ttf" && ! -e $H/myfonts/nowhere.ttf ]]
}
echo "Rubik%5Bwght%5D.ttf wrong" >"$MD/curl-bad"
inst --yes --compositor hyprland
check "fonts of yours are kept when the download fails" eval '[[ $CODE == 1 && $(fonts_in) == 4 ]] && mine_kept'
rm "$MD/curl-bad"
inst --yes --compositor hyprland
r=$(last_run)
expect "with fonts of yours there, the others install" 0 "To undo it"
check "yours kept, links and dangling ones too, never fetched" eval 'mine_kept && ! tail -n "$NFONTS" "$MD/calls" | grep -qE "Anton-Regular|Michroma-Regular"'
check "and the plan names the ones that differ" eval 'has "kept in .*Cinzel\[wght\]\.ttf.*Anton-Regular\.ttf|kept in .*Anton-Regular\.ttf.*Cinzel\[wght\]\.ttf"'
inst --restore "$r" --yes
check "a restore keeps them too" eval '[[ $CODE == 0 && $(fonts_in) == 4 ]] && mine_kept'
fresh
mkdir -p "$H/.local/share" "$H/myfonts"
ln -s "$H/myfonts" "$H/.local/share/fonts"
inst --yes --compositor hyprland
check "a symlinked fonts folder: nothing downloaded, nor written through it" eval '[[ $CODE == 0 && -z $(ls -A "$H/myfonts") ]] && ! called "^curl" && has "fonts is a symlink, so the $NFONTS missing fonts"'

# Stopped part-way: E1's recovery, for fonts.
for at in fonts:3 DOWNLOAD:fetched PLACE:intent PLACE:temp PLACE:placed; do
    fresh
    before=$(fp_all_r)
    case $at in # those of a step, by its number
        DOWNLOAD:*) STEP='download [0-9]+ fonts' at=$(step_of --yes --compositor hyprland):${at#*:} ;;
        PLACE:*) STEP='install the font Cinzel' at=$(step_of --yes --compositor hyprland):${at#*:} ;;
    esac
    XENV="NIRVANA_TEST_INTERRUPT=$at" inst --yes --compositor hyprland
    XENV=
    r=$(last_run)
    check "a run killed at $at is left unfinished" eval '[[ $CODE == 137 && $(tail -n 1 "$r/journal.tsv") != complete ]]'
    inst --yes --compositor hyprland
    expect "the next install won't go ahead ($at)" 1 "stopped part-way"
    inst --restore "$r" --yes
    expect "a restore resolves it ($at)" 0 "Restored|marked restored"
    check "leaving no font behind, and the home as before ($at)" eval '[[ ! -e $H/.local/share/fonts ]] && unchanged fp_all_r'
    inst --yes --compositor hyprland
    check "then it installs whole ($at)" eval '[[ $CODE == 0 ]] && fonts_right'
done
# A download changed after it was checked.
fresh
STEP='install the font Cinzel' step=$(step_of --yes --compositor hyprland)
stopped_at "$((step - 1)):prepared" 'printf "font bytes OF %s\n" "Cinzel%5Bwght%5D.ttf" >"$(last_run)/fonts/Cinzel[wght].ttf"' --yes --compositor hyprland
expect "a download changed after its check isn't installed" 1 "Cinzel\[wght\]\.ttf has changed since it was checked"
check "and the file isn't there" eval '[[ ! -e $F/Cinzel[wght].ttf ]]'
inst --restore "$(last_run)" --yes
expect "that run restores" 0 "Restored"
# A journal as E1 wrote them, its fonts each fetched in a step of its own.
fresh
mkdir -p "$F"; chmod 755 "$H/.local"; mkdir -p "$BK"; chmod 700 "$STATE" "$BK"
r=$BK/20261224T000000Z-abcdef; mkdir -m 700 "$r" "$r/files" "$r/moved" "$r/new"
printf 'as fetched by E1\n' >"$F/Anton-Regular.ttf"; chmod 644 "$F/Anton-Regular.ttf"
{
    printf '#nirvana-shell-journal\t1\n#created\t2026-12-24T00:00:00Z\n#installer\tunknown\t%064d\n#source\t%s\n#home\t%s\n#options\t\n' 0 "$REPO/quickshell" "$H"
    printf 'intent\t1\tfetch\t%s\tmissing\tfile:644:%s\t-\n' "$F/Anton-Regular.ttf" "$(sha256sum <"$F/Anton-Regular.ttf" | cut -d' ' -f1)"
    printf 'done\t1\tok\nintent\t2\trun\t-\tfccache\t-\t-\ndone\t2\tok\ncomplete\n'
} >"$r/journal.tsv"
inst --restore "$r" --yes
expect "a run E1 made restores" 0 "Restored"
check "removing the font it fetched" eval '[[ ! -e $F/Anton-Regular.ttf ]]'

echo "## The font manifest"
FM() { fresh; sed -i "$1" "$REPO/quickshell/fonts.txt"; inst --dry-run --yes; expect "$2" 1 "fonts\.txt:[0-9]+: $3"; }
FM 's/^\(source  google-fonts .*\)[0-9a-f]\{40\}$/\1main/' "a branch instead of a commit" "not a full commit SHA: main"
FM 's/^\(source  google-fonts .*\)[0-9a-f]\{33\}$/\1/' "a short commit" "not a full commit SHA"
FM 's|https://raw.githubusercontent.com/google/fonts|https://example.com/google/fonts|' "another host" "not a GitHub raw-file address"
FM 's|https://raw.githubusercontent.com/google/fonts|http://raw.githubusercontent.com/google/fonts|' "plain http" "not a GitHub raw-file address"
FM '/Anton-Regular/s/ [0-9a-f]\{64\} / abc /' "a bad checksum" "not a SHA-256: abc"
FM '/Anton-Regular/s/ OFL-1.1 / Unknown /' "a licence it doesn't know" "unknown licence Unknown"
FM '/Anton-Regular/s/ OFL-1.1 [0-9]* / OFL-1.1 0 /' "no size" "not a size: 0"
FM '/Anton-Regular/s|ofl/anton/|ofl/../anton/|' "a path with .. in it" "not a plain path"
FM '/Anton-Regular/s| - ofl| ../../evil.ttf ofl|' "a name with a folder in it" "not a plain .ttf name"
FM '/Anton-Regular/s| Anton$||' "no family" "not a 'font SOURCE"
FM '/Anton-Regular/s|^font google-fonts|font elsewhere|' "an unknown source" "unknown source elsewhere"
FM '/Anton-Regular/{p}' "a font listed twice" "Anton-Regular.ttf is listed twice"
FM '1i nonsense' "a line that's neither" "neither a source nor a font line"

echo "## Extras"
fresh
inst --extras --yes --compositor hyprland
check "--extras makes the venvs, journaled" eval '[[ -x $H/ani-env/bin/pip ]] && called "^pip install" && grep -qP "^intent\t[0-9]+\tvenv\t$H/ani-env\t" "$(last_run)/journal.tsv"'
inst --extras --yes --compositor hyprland
check "an existing venv is left alone, with how to update it" eval 'has "ani-env exists, so it.s left alone; to update it yourself"'

echo "## Restoring"
fresh
before=$(fp_all_r)
inst "${Y[@]}"
inst --restore "$(last_run)" --yes
expect "a whole install, restored" 0 "Restored"
check "leaves the home as before, the checkout's state files and IPC list removed too" eval 'unchanged fp_all_r'
fresh
mkdir -p "$H/.config/hypr" "$H/.config/quickshell"
printf -- '-- mine\n' >"$H/.config/hypr/hyprland.lua"
printf 'old shell\n' >"$H/.config/quickshell/shell.qml"
touch -d '2020-01-01' "$H/.config/hypr/hyprland.lua"
before=$(fp_r)
inst --yes --replace-existing --compositor hyprland
r=$(last_run)
inst --restore
expect "restore needs a backup folder named" 1 "--restore needs the backup folder"
mid=$(fp)
inst --restore "$r" --dry-run
expect "a restore dry run says what it would do" 0 "dry run: nothing was changed"
check "and does nothing" eval '[[ $(fp) == "$mid" ]]'
inst --restore "$r" --yes
expect "restore undoes the run" 0 "Restored"
check "everything as before (but the backup folder, the repo, and folders' times)" eval 'unchanged fp_r'
inst --restore "$r" --yes
expect "restoring again finds nothing to undo" 0 "nothing to undo"

fresh
inst --yes --compositor hyprland
r=$(last_run)
printf 'my edit\n' >>"$H/.config/hypr/hyprland.lua"
printf 'my own file\n' >"$H/.config/hypr/mine.txt"
mid=$(fp)
inst --restore "$r" --yes
expect "a file changed since stops the restore" 1 "hyprland.lua has changed since this run created it"
check "before anything is undone" eval '[[ $(fp) == "$mid" ]]'
sed -i '$ d' "$H/.config/hypr/hyprland.lua"
inst --restore "$r" --yes
expect "with the edit undone, it restores" 0 "Restored"
check "a file you added in a folder it made keeps the folder" eval '[[ -f $H/.config/hypr/mine.txt ]] && has "has files of yours now: kept"'

fresh
mkdir -p "$H/.config/quickshell"
printf 'old\n' >"$H/.config/quickshell/a"
inst --yes --replace-existing --copy --compositor hyprland
r=$(last_run)
cp -p "$H/.config/quickshell/shell.qml" "$W/shell.qml"
printf 'edit\n' >>"$H/.config/quickshell/shell.qml"
inst --restore "$r" --yes
expect "a change inside a folder it copied stops the restore" 1 "\.config/quickshell has changed since this run created it"
cat "$W/shell.qml" >"$H/.config/quickshell/shell.qml"
inst --restore "$r" --yes
expect "with the change undone, the copy is removed and the old config put back" 0 "Restored"
check "the old config is back, alone" eval '[[ -d $H/.config/quickshell && ! -L $H/.config/quickshell && $(ls -A "$H/.config/quickshell") == a && $(cat "$H/.config/quickshell/a") == old ]]'
fresh
printf -- '-- mine\n' >"$W/h.lua"
mkdir -p "$H/.config/hypr"; cp "$W/h.lua" "$H/.config/hypr/hyprland.lua"
inst --yes --compositor hyprland
r=$(last_run)
f=$(awk -F'\t' '$1 == "intent" && $3 == "append" { print $7 }' "$r/journal.tsv")
printf 'tampered\n' >"$r/$f"
inst --restore "$r" --yes
expect "a modified backup stops the restore" 1 "has changed since it was made"
rm -f "$r/$f"
inst --restore "$r" --yes
expect "a missing backup stops it" 1 "is missing"

fresh
mkdir -p "$H/.config/hypr"; printf -- '-- mine\n' >"$H/.config/hypr/hyprland.lua"
inst --yes --compositor hyprland
r=$(last_run)
cp "$r/journal.tsv" "$W/j"
bad_journal() { cp "$W/j" "$r/journal.tsv"; eval "$1"; inst --restore "$r" --yes; expect "$2" 1 "${3:-damaged|isn.t a journal|another home}"; }
bad_journal "sed -i '1s/.*/#something else/' \"\$r/journal.tsv\"" "a journal of another kind"
bad_journal "sed -i 's|^\(intent\t[0-9]*\tcopy\t\)$H/|\1/etc/|' \"\$r/journal.tsv\"" "a path outside the home" "outside your home"
bad_journal "sed -i 's|^\(intent\t[0-9]*\tcopy\t\)$H/\.config|\1$H/x/../.config|' \"\$r/journal.tsv\"" "a path with .. in it" "outside your home"
bad_journal "sed -i 's|^\(intent\t[0-9]*\tappend\t[^\t]*\t[^\t]*\t[^\t]*\t\)files/|\1../|' \"\$r/journal.tsv\"" "a backup outside the folder" "damaged"
bad_journal "sed -i 's|^#home\t.*|#home\t/home/someone|' \"\$r/journal.tsv\"" "a journal for another home"
bad_journal "sed -i '0,/^intent/s/^intent\t[0-9]*/intent\t999/' \"\$r/journal.tsv\"" "steps out of order"
bad_journal "sed -i 's/^done\t2\tok$/done\t2\tok\ndone\t2\tok/' \"\$r/journal.tsv\"" "a step finished twice"
bad_journal "sed -i '0,/^intent/s/^intent\t\([0-9]*\)\t[a-z_]*/intent\t\1\tdelete_everything/' \"\$r/journal.tsv\"" "an unknown kind of step"
bad_journal "sed -i '0,/\tmissing\t/s/\tmissing\t/\tfile:644:nothex\t/' \"\$r/journal.tsv\"" "a bad state"
bad_journal "printf 'rm -rf /\n' >>\"\$r/journal.tsv\"" "a line it doesn't know"
: >"$r/journal.tsv"
inst --restore "$r" --yes
expect "an empty journal" 1 "journal.tsv is empty"
printf 'temp\t1\t%s\tmissing\n' "$H/x" >"$r/restore.tsv"
inst --restore "$r" --yes
expect "an empty journal, with a restore.tsv that isn't" 1 "journal.tsv is empty"
cp "$W/j" "$r/journal.tsv"
inst --restore "$r" --yes
expect "a restore.tsv that's damaged is named, with its line" 1 "restore.tsv is damaged at line 1"
rm -f "$r/restore.tsv"
inst --restore "$H/elsewhere" --yes
expect "a folder that isn't one of its backups" 1 "no such backup folder|isn.t one of the installer"
inst --restore "$STATE" --yes
expect "the state folder itself isn't a backup" 1 "isn.t one of the installer"
ln -s "$r" "$BK/alias"
inst --restore "$BK/alias" --yes
expect "a symlink to a backup isn't taken" 1 "symlink|isn.t one of the installer"
rm "$BK/alias"
chmod 755 "$r"
inst --restore "$r" --yes
expect "a backup folder others can read isn't trusted" 1 "isn.t private to you"
chmod 700 "$r"

echo "## Interruptions"
fresh
mkdir -p "$H/.config/hypr"
printf -- '-- mine\n' >"$H/.config/hypr/hyprland.lua"
before=$(fp_r)
XENV="NIRVANA_TEST_INTERRUPT=$( (cd "$H" && env -i HOME="$H" PATH="$PATH_T" MD="$MD" bash "$INST" --dry-run --yes --compositor hyprland 2>&1) | grep -nE '^ +[0-9]+\. add require' | sed -E 's/.* ([0-9]+)\. .*/\1/'):intent" inst --yes --compositor hyprland
XENV=
check "a run killed after journaling a change, before making it" eval '[[ $CODE == 137 ]]'
r=$(last_run)
check "its journal has the step's intent but no done" eval '[[ $(tail -n 1 "$r/journal.tsv") == intent* ]]'
inst --yes --compositor hyprland
expect "the next install stops: an earlier run stopped part-way" 1 "stopped part-way.*|--restore"
inst --restore "$r" --yes
expect "it restores" 0 "Restored"
check "to just as before" eval 'unchanged fp_r'
inst --yes --compositor hyprland
expect "and then installs again" 0 "To undo it"

fresh
mkdir -p "$H/.config/hypr"
printf -- '-- mine\n' >"$H/.config/hypr/hyprland.lua"
before=$(fp_r)
step=$( (cd "$H" && env -i HOME="$H" PATH="$PATH_T" MD="$MD" bash "$INST" --dry-run --yes --compositor hyprland 2>&1) | grep -nE '^ +[0-9]+\. add require' | sed -E 's/.* ([0-9]+)\. .*/\1/')
XENV="NIRVANA_TEST_INTERRUPT=$step:placed" inst --yes --compositor hyprland
XENV=
check "a run killed after making a change, before journaling it done" eval '[[ $CODE == 137 ]] && grep -q "require(\"quickshell\")" "$H/.config/hypr/hyprland.lua"'
inst --restore "$(last_run)" --yes
expect "restores too" 0 "Restored"
check "to just as before" eval 'unchanged fp_r'

fresh
mkdir -p "$H/.config/hypr"
printf -- '-- mine\n' >"$H/.config/hypr/hyprland.lua"
XENV="NIRVANA_TEST_INTERRUPT=1:intent" inst --yes --compositor hyprland
XENV=
check "a run killed at its first step, before changing anything" eval '[[ $CODE == 137 ]]'
r=$(last_run)
inst --restore "$r" --dry-run
expect "a restore dry run finds nothing to undo" 0 "nothing to undo"
check "and doesn't mark it" eval '[[ ! -e $r/restored ]]'
inst --restore "$r" --yes
expect "the restore marks it resolved (review finding)" 0 "Nothing to undo: .* is marked restored"
inst --yes --compositor hyprland
expect "so the next install goes ahead" 0 "To undo it"

echo "## Backups that can't be made"
fresh
mkdir -p "$H/.config/hypr"
printf -- '-- mine\n' >"$H/.config/hypr/hyprland.lua"
before=$(fp_ns)
XENV="NIRVANA_TEST_FAIL=backupdir:0" inst --yes --compositor hyprland
XENV=
expect "no backup folder: it stops" 1 "couldn.t create a backup folder"
check "before changing anything" eval 'unchanged fp_ns'
step=$( (cd "$H" && env -i HOME="$H" PATH="$PATH_T" MD="$MD" bash "$INST" --dry-run --yes --compositor hyprland 2>&1) | grep -nE '^ +[0-9]+\. add require' | sed -E 's/.* ([0-9]+)\. .*/\1/')
XENV="NIRVANA_TEST_FAIL=backup:$step" inst --yes --compositor hyprland
XENV=
expect "a backup copy that fails stops it" 1 "couldn.t back up .*hyprland.lua; stopped before changing it"
check "with hyprland.lua unchanged" eval '[[ $(cat "$H/.config/hypr/hyprland.lua") == "-- mine" ]]'
inst --restore "$(last_run)" --yes
expect "and what it did before is restorable" 0 "Restored"
fresh
mkdir -p "$STATE"
chmod 755 "$STATE"
inst --yes --compositor hyprland
expect "a state folder others can read stops it" 1 "should be private"
fresh
mkdir -p "$H/.local" "$H/elsewhere"
ln -s "$H/elsewhere" "$H/.local/state"
inst --yes --compositor hyprland
expect "a symlinked state folder on the way stops it" 1 "couldn.t create|isn.t a folder|symlink"
check "with nothing written where it points" eval '[[ -z $(ls -A "$H/elsewhere") ]]'

echo "## One run at a time"
fresh
mkdir -p "$STATE"; chmod 700 "$STATE"
mkdir -m 700 "$BK"
: >"$STATE/lock"
( exec 9>>"$STATE/lock"; flock 9; sleep 5 ) &
holder=$!
sleep 0.5
inst --yes --compositor hyprland
expect "an install while another runs stops" 1 "another install, update or restore is running"
inst --dry-run --yes --compositor hyprland
expect "a dry run then says so too" 1 "another install, update or restore is running"
inst --restore "$BK/x" --yes
expect "and a restore" 1 "another install, update or restore is running"
kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null

echo "## Updating is disabled in the preview"
fresh
inst --yes --compositor hyprland
head_before=$(git -C "$REPO" rev-parse HEAD); reflog_before=$(git -C "$REPO" reflog | wc -l)
before=$(fp)
inst --update --yes --compositor hyprland
expect "--update refuses (review finding)" 1 "--update is disabled in this preview"
inst --update --dry-run --yes
expect "a dry run too" 1 "--update is disabled"
inst --yes --finish-update "$head_before"
expect "and the internal --finish-update can't get round it" 1 "--finish-update is disabled"
check "nothing changed, git included" eval 'unchanged fp && [[ $(git -C "$REPO" rev-parse HEAD) == "$head_before" && $(git -C "$REPO" reflog | wc -l) == "$reflog_before" ]]'

echo "## Changes made while it waits for you (review findings)"
# Restore: a folder on the way (yours, from before the install) replaced by
# a symlink to a copy of it.
fresh
mkdir -p "$H/.config/hypr"; printf -- '-- mine\n' >"$H/.config/hypr/hyprland.lua"
inst --yes --compositor hyprland
r=$(last_run)
cp -a "$H/.config/hypr" "$H/other-hypr"; rm -rf "$H/.config/hypr"; ln -s "$H/other-hypr" "$H/.config/hypr"
saved=$( (cd "$H/other-hypr" && find . -printf '%p %y %s %T@\n' | sort; find . -type f -exec sha256sum {} +) )
inst --restore "$r" --dry-run
expect "restore planning sees a symlinked folder on the way" 1 "\.config/hypr is a symlink, so .* can't be restored safely"
inst --restore "$r" --yes
expect "and won't restore through it" 1 "\.config/hypr is a symlink"
check "what the symlink points to is untouched" eval '[[ $( (cd "$H/other-hypr" && find . -printf "%p %y %s %T@\n" | sort; find . -type f -exec sha256sum {} +) ) == "$saved" ]]'
# The same, made while the restore waits for its yes.
fresh
mkdir -p "$H/.config/hypr"; printf -- '-- mine\n' >"$H/.config/hypr/hyprland.lua"
inst --yes --compositor hyprland
r=$(last_run)
paused "This puts files back only" 'cp -a "$H/.config/hypr" "$H/other-hypr"; rm -rf "$H/.config/hypr"; ln -s "$H/other-hypr" "$H/.config/hypr"' --restore "$r"
expect "a folder replaced by a symlink after the restore's yes stops it" 1 "is a symlink, so .* isn't changed; stopped"
check "with what it points to untouched" eval '[[ -f $H/other-hypr/hyprland.lua && -f $H/other-hypr/quickshell.lua ]]'
# Restore: an edit made while it waits for its yes.
fresh
mkdir -p "$H/.config/hypr"; printf -- '-- mine\n' >"$H/.config/hypr/hyprland.lua"
inst --yes --compositor hyprland
r=$(last_run)
paused "This puts files back only" 'printf -- "-- my new edit\n" >>"$H/.config/hypr/hyprland.lua"' --restore "$r"
expect "an edit made while the restore waits stops it" 1 "hyprland.lua changed while restoring, so it isn.t changed"
check "and the edit is kept" eval 'grep -q "my new edit" "$H/.config/hypr/hyprland.lua"'
# Install: a folder replaced by a symlink after the plan was agreed.
fresh
mkdir -p "$H/.config/hypr"; printf -- '-- mine\n' >"$H/.config/hypr/hyprland.lua"
paused "undoes them\." 'cp -a "$H/.config/hypr" "$H/other-hypr"; rm -rf "$H/.config/hypr"; ln -s "$H/other-hypr" "$H/.config/hypr"' --compositor hyprland --github ""
expect "an install stops at a folder made a symlink after its plan" 1 "\.config/hypr is a symlink, so .* isn.t changed; stopped"
check "writing nothing through it" eval '[[ $(cat "$H/other-hypr/hyprland.lua") == "-- mine" && ! -e $H/other-hypr/quickshell.lua ]]'

echo "## Temporary files (review findings, v1.2)"
# A symlink where v1.1 would have put a restore's temporary file, pointing
# outside the home: never written through.
fresh
mkdir -p "$H/.config/hypr"; printf -- '-- mine\n' >"$H/.config/hypr/hyprland.lua"
inst --yes --compositor hyprland
r=$(last_run); rid=${r##*/}
sid=$(awk -F'\t' '$1 == "intent" && $3 == "append" { print $2 }' "$r/journal.tsv")
printf 'precious\n' >"$W/outside-file"
ln -s "$W/outside-file" "$H/.config/hypr/.hyprland.lua.nirvana-$rid-restore-$sid"
inst --restore "$r" --yes
expect "a restore with a symlink at a predictable temporary name" 0 "Restored"
check "writes nothing through it: the file outside the home is untouched" eval '[[ $(cat "$W/outside-file") == precious ]]'
check "and leaves the symlink, not its own, alone" eval '[[ -L $H/.config/hypr/.hyprland.lua.nirvana-$rid-restore-$sid ]]'
check "having put hyprland.lua back" eval '[[ $(cat "$H/.config/hypr/hyprland.lua") == "-- mine" ]]'
# Files named like temporary files, but not the run's: never removed.
fresh
mkdir -p "$H/.config/hypr"; printf -- '-- mine\n' >"$H/.config/hypr/hyprland.lua"
inst --yes --compositor hyprland
r=$(last_run); rid=${r##*/}
sid=$(awk -F'\t' '$1 == "intent" && $3 == "append" { print $2 }' "$r/journal.tsv")
printf 'mine\n' >"$H/.config/hypr/.hyprland.lua.nirvana-$rid-$sid"
printf 'mine too\n' >"$H/.config/hypr/.hyprland.lua.nirvana-ABCDEFGH"
inst --restore "$r" --yes
expect "a restore beside files named like temporary ones" 0 "Restored"
check "leaves them: they aren't in the journal" eval '[[ $(cat "$H/.config/hypr/.hyprland.lua.nirvana-$rid-$sid") == mine && $(cat "$H/.config/hypr/.hyprland.lua.nirvana-ABCDEFGH") == "mine too" ]]'
# A run stopped with a filled temporary file: restore removes it, if it's
# as journaled; if it's changed since, it's a conflict, left alone.
fresh
mkdir -p "$H/.config/hypr"; printf -- '-- mine\n' >"$H/.config/hypr/hyprland.lua"
STEP='add require' step=$(step_of --yes --compositor hyprland)
XENV="NIRVANA_TEST_INTERRUPT=$step:temp" inst --yes --compositor hyprland
XENV=
r=$(last_run)
left=$(find "$H/.config/hypr" -maxdepth 1 -name '.hyprland.lua.nirvana-*' | head -n 1)
check "a run killed with a filled temporary file leaves it, journaled" eval '[[ $CODE == 137 && -f $left ]] && grep -qF "$left" "$r/journal.tsv"'
cp -p "$left" "$W/left"
printf 'changed\n' >>"$left"
inst --restore "$r" --yes
expect "a journaled temporary file changed since is a conflict" 1 "an unfinished file of this run.s, has changed since: left alone"
check "and is left alone" eval '[[ -f $left ]] && grep -q changed "$left"'
cat "$W/left" >"$left"; touch -r "$W/left" "$left"
inst --restore "$r" --yes
expect "as journaled, it's removed" 0 "Restored"
check "with everything else as before" eval '[[ ! -e $left && $(cat "$H/.config/hypr/hyprland.lua") == "-- mine" ]]'

# A restore stopped right after creating restore.tsv leaves it empty.
fresh
before=$(fp_all_r)
inst --yes --compositor hyprland
r=$(last_run)
: >"$r/restore.tsv"
inst --restore "$r" --yes
expect "an empty restore.tsv doesn't stop a restore (review finding)" 0 "Restored"
check "which leaves the home as before" eval 'unchanged fp_all_r'

echo "## The restore fingerprints"
# They don't depend on how a file system sizes folders, and still notice
# everything else.
fresh
mkdir -p "$H/d"; printf 'one\n' >"$H/d/f"; ln -s f "$H/d/l"; touch -d '2020-01-01' "$H/d/f"
for f in fp_r fp_all_r; do
    before=$($f)
    check "$f gives folders no size" eval '! grep -qE "^[^ ]+ d [0-7]+ " <<<"$before" && grep -qx "./d d 755" <<<"$before"'
    missed=
    for change in 'chmod 700 "$H/d"' 'chmod 600 "$H/d/f"' 'printf "two\n" >"$H/d/f"; touch -d 2020-01-01 "$H/d/f"' \
        'printf more >>"$H/d/f"; touch -d 2020-01-01 "$H/d/f"' 'touch "$H/d/f"' 'ln -sfn x "$H/d/l"' 'mkdir "$H/d/new"' 'rm "$H/d/l"'; do
        rm -rf "$W/d"; cp -a "$H/d" "$W/d"
        eval "$change"
        [[ $($f) != "$before" ]] || missed+=" [$change]"
        rm -rf "$H/d"; cp -a "$W/d" "$H/d"
    done
    check "$f notices modes, contents, sizes, times, link targets and entries$missed" eval '[[ -z $missed && $($f) == "$before" ]]'
done

echo "## Edits made in the middle of a step (review finding, v1.2)"
for phase in read prepared; do
    fresh
    mkdir -p "$H/.config/hypr"; printf -- '-- mine\n' >"$H/.config/hypr/hyprland.lua"
    STEP='add require' step=$(step_of --yes --compositor hyprland)
    stopped_at "$step:$phase" 'printf -- "-- edited just then\n" >>"$H/.config/hypr/hyprland.lua"' --yes --compositor hyprland
    expect "an edit made just after the original is read ($phase) stops the step" 1 "changed while it was backed up|doesn.t match it|changed while installing"
    check "the edit is kept, and nothing is added from the older version ($phase)" eval '[[ $(cat "$H/.config/hypr/hyprland.lua") == $'"'"'-- mine\n-- edited just then'"'"' ]]'
done

echo "## Copy installs with an IPC list in the source (review finding, v1.2)"
fresh
printf '[]\n' >"$REPO/quickshell/ipc-commands.json"
before=$(fp_all_r)
inst --yes --copy --compositor hyprland
r=$(last_run)
check "the copy's IPC list is regenerated, journaled as a change" eval 'grep -qP "^intent\t[0-9]+\tgenerate\t$H/.config/quickshell/ipc-commands.json\tfile:" "$r/journal.tsv" && [[ $(cat "$H/.config/quickshell/ipc-commands.json") != "[]" ]]'
inst --restore "$r" --yes
expect "and the whole install restores" 0 "Restored"
check "leaving the home as before" eval 'unchanged fp_all_r'

echo "## Restore simulation only reads (review finding)"
fresh
inst --yes --copy --compositor hyprland
r=$(last_run)
mkdir -p "$H/real-config"
cp -p "$H/.config/quickshell/config/workspacedisc.json" "$H/real-config/"
rm -rf "$H/.config/quickshell/config"; ln -s "$H/real-config" "$H/.config/quickshell/config"
inst --restore "$r" --dry-run
expect "a symlink inside a copied folder is a conflict" 1 "can.t be restored safely|has changed since"
check "and the dry run deleted nothing through it" eval '[[ -f $H/real-config/workspacedisc.json ]]'
inst --restore "$r" --yes
check "nor did the real restore" eval '[[ $CODE == 1 && -f $H/real-config/workspacedisc.json ]]'

echo "## Copy installs generate the IPC list they journal (review)"
fresh
inst --yes --copy --compositor hyprland
r=$(last_run)
check "the IPC list is in the copy" eval '[[ -f $H/.config/quickshell/ipc-commands.json ]]'
check "and journaled there" eval 'grep -qP "^intent\t[0-9]+\tgenerate\t$H/.config/quickshell/ipc-commands.json\t" "$r/journal.tsv"'
check "not written into the checkout" eval '[[ ! -e $REPO/quickshell/ipc-commands.json ]]'

echo "## The manifest"
fresh
printf 'pkg base nonsense-group-line\n' >>"$REPO/quickshell/dependencies.txt"
inst --dry-run --yes
expect "a malformed manifest line stops it" 1 "not a .pkg GROUP NAME SOURCE. line"
fresh
printf 'pkg base yay aur\n' >>"$REPO/quickshell/dependencies.txt"
inst --dry-run --yes
expect "an AUR package outside optional stops it" 1 "only optional packages may come from the AUR"

echo "## The tests catch broken installers"
# The seeding guarantees above, against installers broken on purpose: each
# plants one regression in the seeding step, and the guarantee must fail.
seeding_world() { # an existing hyprland.lua, a config.kdl link, a dangling colors.lua link
    mkdir -p "$H/.config/hypr" "$H/.config/niri" "$H/elsewhere"
    printf -- '-- mine\nrequire("quickshell")\n' >"$H/.config/hypr/hyprland.lua"
    printf '// mine' >"$H/elsewhere/config.kdl"
    ln -s "$H/elsewhere/config.kdl" "$H/.config/niri/config.kdl"
    ln -s "$H/nowhere.lua" "$H/.config/hypr/colors.lua"
    touch -d '2020-01-01' "$H/.config/hypr/hyprland.lua" "$H/elsewhere/config.kdl"
    touch -h -d '2020-01-01' "$H/.config/niri/config.kdl"
    cp -p "$H/.config/hypr/hyprland.lua" "$W/s.lua"; cp -p "$H/elsewhere/config.kdl" "$W/s.kdl"
    s_h=$(meta "$H/.config/hypr/hyprland.lua") s_l=$(meta "$H/.config/niri/config.kdl") s_t=$(meta "$H/elsewhere/config.kdl")
}
seeding_kept() {
    [[ $CODE == 0 ]] && cmp -s "$H/.config/hypr/hyprland.lua" "$W/s.lua" && [[ $(meta "$H/.config/hypr/hyprland.lua") == "$s_h" ]] &&
        [[ -L $H/.config/niri/config.kdl && $(readlink "$H/.config/niri/config.kdl") == "$H/elsewhere/config.kdl" && $(meta "$H/.config/niri/config.kdl") == "$s_l" ]] &&
        cmp -s "$H/elsewhere/config.kdl" "$W/s.kdl" && [[ $(meta "$H/elsewhere/config.kdl") == "$s_t" ]] &&
        [[ -L $H/.config/hypr/colors.lua && ! -e $H/nowhere.lua ]]
}
conf_world() {
    mkdir -p "$H/.config/hypr"
    printf '# hyprlang\n' >"$H/.config/hypr/hyprland.conf"
    touch -d '2020-01-01' "$H/.config/hypr/hyprland.conf"
    cp -p "$H/.config/hypr/hyprland.conf" "$W/s.conf"; s_c=$(meta "$H/.config/hypr/hyprland.conf")
}
conf_kept() {
    [[ $CODE == 0 && ! -e $H/.config/hypr/hyprland.lua && ! -L $H/.config/hypr/hyprland.lua ]] &&
        cmp -s "$H/.config/hypr/hyprland.conf" "$W/s.conf" && [[ $(meta "$H/.config/hypr/hyprland.conf") == "$s_c" ]]
}
fresh; seeding_world; inst --yes --compositor both
check "(as it is, the seeding guarantees hold)" seeding_kept
fresh; conf_world; inst --yes --compositor hyprland
check "(and the hyprland.conf ones)" conf_kept

# broken NAME WORLD KEPT SED-SCRIPT: the installer changed by the sed script
# (which must change it) breaks the guarantee.
broken() {
    fresh
    sed -i "$4" "$INST"
    if cmp -s "$INST" "$TPL/repo/quickshell/install.sh"; then fail "$1 (the installer didn't change)"; return; fi
    "$2"
    inst --yes --compositor both
    if "$3"; then fail "$1"; show; else ok "$1"; fi
}
# A line planted in plan_dotfiles(), before it plans the copy.
PLANT='/^        plan_copy "\$src" "\$dest" 644 "create \$(tilde "\$dest") from dotfiles-defaults\/" \\$/i\'
broken "a newline added to an existing config is caught" seeding_world seeding_kept "$PLANT"'
        [[ -f $dest ]] \&\& echo >>"$dest"'
broken "an existing config touched is caught" seeding_world seeding_kept "$PLANT"'
        [[ -e $dest \&\& ! -L $dest ]] \&\& touch "$dest"'
broken "an existing config's mode changed is caught" seeding_world seeding_kept "$PLANT"'
        [[ -f $dest \&\& ! -L $dest ]] \&\& chmod 600 "$dest"'
broken "an existing config replaced by an identical copy is caught" seeding_world seeding_kept "$PLANT"'
        [[ -f $dest \&\& ! -L $dest ]] \&\& cp -p "$dest" "$dest.t" \&\& mv "$dest.t" "$dest"'
broken "a link replaced by a copy of its file is caught" seeding_world seeding_kept "$PLANT"'
        [[ -L $dest \&\& -e $dest ]] \&\& cp --remove-destination "$(readlink -f "$dest")" "$dest"'
broken "a link pointed elsewhere is caught" seeding_world seeding_kept "$PLANT"'
        [[ -L $dest \&\& -e $dest ]] \&\& ln -sfn /dev/null "$dest"'
broken "a write through a link is caught" seeding_world seeding_kept "$PLANT"'
        [[ -L $dest \&\& -e $dest ]] \&\& printf x >>"$dest"'
broken "an existing hyprland.conf touched is caught" conf_world conf_kept '/^        rel=\${src#"\$base\/"}$/a\
        [[ -e $CONFIG_HOME/hypr/hyprland.conf ]] \&\& touch "$CONFIG_HOME/hypr/hyprland.conf"'
broken "seeding that fails is caught" seeding_world seeding_kept '/^    done < <(find "\$base" -type f -print0 | sort -z)$/a\
    return 3'
broken "seeding that hides a hyprland.conf is caught" conf_world conf_kept \
    '/^            \[\[ \$rel == hypr\/hyprland.lua \&\& ( -e \$CONFIG_HOME\/hypr\/hyprland.conf/d'
broken "an installer that overwrites existing files is caught" seeding_world seeding_kept \
    's/^    \[\[ \$(kind_of "\$2") == missing \]\] || return 0$/    :/'
broken "an installer that writes through dangling links is caught" seeding_world seeding_kept \
    's/^    if \[\[ -L \$p \]\]; then printf link$/    if false; then printf link/;s/^        if \[\[ -L \$dest \&\& ! -e \$dest \]\]; then$/        if false; then/;s/^            \[\[ -e \$path || -L \$path \]\] \&\& die "\$(tilde "\$path") appeared while installing; stopped before changing it" ;;$/            : ;;/;s/^        copy | text | fetch) \[\[ -e \$path || -L \$path \]\] \&\& .*$/        copy | text | fetch) : ;;/;s/^    mv -T -- "\$tmp" "\$path" || { rm -f -- "\$tmp"; die "couldn.t put \$(tilde "\$path") in place; stopped"; }$/    cat -- "$tmp" >"$path" \&\& chmod "$mode" -- "$path" || die x/'

echo
if ((bad)); then echo "$n checks: some FAILED"; exit 1; fi
echo "$n checks: all passed"
