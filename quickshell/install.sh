#!/usr/bin/env bash
# Nirvana Shell installer (Arch Linux + Hyprland or niri). Based on the
# installer of Dhrruv Sharma's shell, https://github.com/dhrruvsharma/shell.
#
#   ./install.sh                  plan the install, show the plan, then ask
#   ./install.sh --dry-run        show the plan only: changes nothing, no network
#   ./install.sh --copy           copy the config instead of symlinking it
#   ./install.sh --no-deps        skip packages and fonts (lists what's missing)
#   ./install.sh --extras         also install ollama, github-cli and go, and create
#                                 the Python venvs for anime/manga/novel
#   ./install.sh --no-hypr        no starter config for Hyprland
#   ./install.sh --no-niri        no starter config for niri
#   ./install.sh --compositor C   hyprland, niri or both: which to install and set up
#                                 (otherwise those already installed, or Hyprland)
#   ./install.sh --github USER    GitHub user for the contributions widget
#                                 (asked otherwise; blank disables it)
#   ./install.sh --yes            don't ask (an existing ~/.config/quickshell is
#                                 still only replaced with --replace-existing)
#   ./install.sh --replace-existing
#                                 allow replacing an existing ~/.config/quickshell
#   ./install.sh --restore DIR    undo the run whose backup folder is DIR
#                                 (with --dry-run: show what it would do);
#                                 quit the shell first, and undo the newest
#                                 run first. The shell's settings are kept in
#                                 DIR/archive
#   (--update is disabled in this preview: see the README)
#
# Each change is planned first and shown; then, once you agree, made one step
# at a time, each written to a journal before it's made, with a copy of what it
# changes, in a backup folder of the run's own under
# ~/.local/state/nirvana-shell/backups. Existing files are never followed
# through symlinks, nor written where a folder on the way is one (checked
# again right before each change). Packages are installed only on a fully
# upgraded system, and never by upgrading it: that's yours to do, with your
# distribution's updater. --restore undoes file changes only, not packages
# installed nor git changes. The checkout must be inside your home folder.
#
# Your own Hyprland, niri, matugen, kitty, cava and rofi configs are never
# changed nor added to: a starter is installed only where the folder for it is
# missing or empty. It's checked by its compositor then, and this exits with 1,
# now and on every later run, for as long as it's refused.
# Optional keys and settings to copy from are in references/.
#
# Fonts come from fixed upstream revisions listed in fonts.txt. All the missing
# ones are downloaded and checked (size and SHA-256) before any is installed:
# if one fails, none is, the rest is still set up, and this exits with 1.
set -euo pipefail
umask 022

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_DIR=${SRC_DIR%/*}
HOME=${HOME%/}
CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
STATE_HOME="${XDG_STATE_HOME:-$HOME/.local/state}"
TARGET="$CONFIG_HOME/quickshell"
BIN_DIR="$HOME/.local/bin"
DATA_DIR="$HOME/.local/share/quickshell"
FONT_DIR="$HOME/.local/share/fonts/quickshell-themes"
STATE="$STATE_HOME/nirvana-shell"
BACKUPS="$STATE/backups"
LOCK="$STATE/lock"
MANIFEST="$SRC_DIR/dependencies.txt"
FONTS="$SRC_DIR/fonts.txt"

MODE=link
DEPS=1
EXTRAS=0
ASSUME_YES=0
DRY=0
REPLACE=0
HYPR=1
NIRI=1
COMPOSITOR=
GITHUB_USER=
GITHUB_SET=0
RESTORE_DIR=
RESTORE=0
ORIG_ARGS=("$@")

# venv path : pip packages (the paths are set in services/ReaderEnv.qml)
VENVS=(
    "$HOME/ani-env:flask requests"
    "$HOME/.venv/manga:curl_cffi requests"
    "$HOME/novel-env:curl_cffi requests"
)

info() { printf '\033[1;34m::\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m!!\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mxx\033[0m %s\n' "$*" >&2; exit 1; }

confirm() {
    ((ASSUME_YES)) && return 0
    local reply
    read -rp "$1 [y/N] " reply || return 1
    [[ $reply =~ ^([Yy]|[Yy][Ee][Ss])$ ]]
}

cancelled() { warn "Cancelled, nothing was changed"; exit 1; }

usage() { sed -n '2,46p' "$0" | sed 's/^# \{0,1\}//'; exit 0; }

# needs_value OPTION ARGS...: the option's value is there.
needs_value() { (($# >= 2)) || die "$1 needs a value"; }
while (($#)); do
    case $1 in
        --copy)    MODE=copy ;;
        --no-deps) DEPS=0 ;;
        --extras)  EXTRAS=1 ;;
        --no-hypr) HYPR=0 ;;
        --no-niri) NIRI=0 ;;
        --compositor) needs_value "$@"; COMPOSITOR=$2; shift ;;
        --github)  needs_value "$@"; GITHUB_USER=$2; GITHUB_SET=1; shift ;;
        -y|--yes)  ASSUME_YES=1 ;;
        -n|--dry-run) DRY=1 ;;
        --replace-existing) REPLACE=1 ;;
        # Updating a live checkout isn't interruption-safe yet: off in the preview.
        --update) die "--update is disabled in this preview (it isn't safe to interrupt yet). To update, pull the checkout with git yourself, then run ./install.sh --dry-run to see what setup that needs" ;;
        --restore) (($# >= 2)) || die "--restore needs the backup folder to restore (see ls $BACKUPS)"
            RESTORE=1; RESTORE_DIR=$2; shift ;;
        --finish-update) die "--finish-update is disabled in this preview, with --update" ;;
        -h|--help) usage ;;
        *) die "unknown option: $1" ;;
    esac
    shift
done

[[ $EUID -eq 0 ]] && die "run as your normal user, not root"

# The checkout, as a path inside your home folder (which may be a symlink),
# with no symlink below it: the installer works inside your home only.
HOME_P=$(cd -- "$HOME" 2>/dev/null && pwd -P) || die "your home folder $HOME isn't there"
[[ $SRC_DIR == "$HOME_P"/* ]] ||
    die "the checkout ($SRC_DIR) must be inside your home folder, with no symlink on the way (clone it to ~/nirvana-shell, say); nothing was changed"
SRC_DIR=$HOME/${SRC_DIR#"$HOME_P"/}
REPO_DIR=${SRC_DIR%/*}
((RESTORE)) && [[ -z $RESTORE_DIR ]] && die "--restore needs the backup folder to restore (see ls $STATE/backups)"

# ── Small helpers ────────────────────────────────────────────────────────────

US=$'\x1f'
hex() { od -An -v -tx1 | tr -d ' \n'; }
sha() { sha256sum -- "$1" | cut -d' ' -f1; }
tilde() { if [[ $1 == "$HOME"/* ]]; then printf '~/%s' "${1#"$HOME"/}"; else printf '%s' "$1"; fi; }
sync_file() { sync -- "$1" 2>/dev/null || sync; }
rev() { git -C "$SRC_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown; }

# A plain absolute path: no //, /./, /../, trailing /, tab, newline or \x1f.
normal_path() {
    local p=$1
    [[ $p == /* && $p != *//* && $p != */./* && $p != */../* && $p != */. && $p != */.. &&
        ( $p == / || $p != */ ) && $p != *$'\t'* && $p != *$'\n'* && $p != *"$US"* ]]
}

for p in "$HOME" "$CONFIG_HOME" "$STATE_HOME" "$SRC_DIR"; do
    normal_path "$p" || die "not a plain path: $p"
done
for p in "$CONFIG_HOME" "$STATE_HOME"; do
    [[ $p == "$HOME"/* ]] || die "$p is outside your home folder; this installer only writes inside it"
done

# A folder's whole contents, as one checksum: names, types, modes, link
# targets and file contents (not times). Only reads: find doesn't follow
# symlinks, so nothing outside the folder is looked at. Paths named in the
# array TREE_SKIP (relative to the folder) are left out, with what's in them.
TREE_SKIP=()
TREE_ADD=()
tree_hash() {
    (
        cd -- "$1" || exit 1
        {
            find . -mindepth 1 \( -type l -printf 'l %m %P -> %l\0' \) -o \( -type d -printf 'd %m %P\0' \) \
                -o \( -type f -printf 'f %m %P\0' \) -o -printf '? x %P\0'
            find . -mindepth 1 -type f -exec sha256sum -z -- {} +
        } | if ((${#TREE_SKIP[@]} || ${#TREE_AS[@]} || ${#TREE_ADD[@]})); then tree_skip; else cat; fi | LC_ALL=C sort -z | sha256sum | cut -d' ' -f1
    )
}
# The records of tree_hash, but those for paths in TREE_SKIP (or inside them),
# and with the files in TREE_AS (path -> file:MODE:SHA256) as that says. The
# files in TREE_ADD aren't there now: their records, from TREE_AS, are added.
declare -A TREE_AS=()
tree_skip() {
    local rec path s as
    while IFS= read -r -d '' rec; do
        if [[ $rec =~ ^[0-9a-f]{64}\ \ \./ ]]; then
            path=${rec#*  ./}
        elif [[ $rec == l\ * ]]; then
            path=${rec#l * }
            path=${path% -> *}
        else
            path=${rec#? * }
        fi
        for s in "${TREE_SKIP[@]}"; do
            [[ $path == "$s" || $path == "$s"/* ]] && continue 2
        done
        if [[ -n ${TREE_AS[$path]-} ]]; then
            as=${TREE_AS[$path]#file:}
            if [[ $rec == f\ * ]]; then rec="f ${as%%:*} $path"; else rec="${as##*:}  ./$path"; fi
        fi
        printf '%s\0' "$rec"
    done
    for path in "${TREE_ADD[@]}"; do
        as=${TREE_AS[$path]#file:}
        printf 'f %s %s\0%s  ./%s\0' "${as%%:*}" "$path" "${as##*:}" "$path"
    done
}

# What's at a path: missing, file:MODE:SHA256, link:TARGET-IN-HEX,
# dir:MODE:TREE-HASH or other. Links are never followed.
state_of() {
    local p=$1
    if [[ -L $p ]]; then
        printf 'link:%s' "$(printf '%s' "$(readlink -- "$p")" | hex)"
    elif [[ -d $p ]]; then
        printf 'dir:%s:%s' "$(stat -c %a -- "$p")" "$(tree_hash "$p")"
    elif [[ -f $p ]]; then
        printf 'file:%s:%s' "$(stat -c %a -- "$p")" "$(sha "$p")"
    elif [[ -e $p ]]; then
        printf other
    else
        printf missing
    fi
}

# A folder only you can use, made if missing: not a symlink, yours, mode 700.
private_dir() {
    local d=$1 why
    why=$(why_unsafe "$d")
    [[ -z $why ]] || die "$why, so $(tilde "$d") can't be used safely; nothing was changed"
    if [[ ! -e $d && ! -L $d ]]; then
        ((DRY)) && return 0
        mkdir -p -- "${d%/*}" && mkdir -m 700 -- "$d" || die "couldn't create $(tilde "$d")"
    fi
    [[ -d $d && ! -L $d ]] || die "$(tilde "$d") isn't a folder (or is a symlink); nothing was changed"
    [[ $(stat -c %u -- "$d") == "$EUID" ]] || die "$(tilde "$d") isn't yours; nothing was changed"
    [[ $(stat -c %a -- "$d") == 700 ]] || die "$(tilde "$d") should be private (chmod 700 it); nothing was changed"
}

# ── One run at a time ────────────────────────────────────────────────────────
# Install, update and restore take $LOCK; a dry run only checks it.

take_lock() {
    if ((DRY)); then
        [[ -f $LOCK && ! -L $LOCK ]] || return 0
        exec 8<"$LOCK"
        flock -n -s 8 || die "another install, update or restore is running"
        return 0
    fi
    private_dir "$STATE"
    private_dir "$BACKUPS"
    [[ -L $LOCK ]] && die "$(tilde "$LOCK") is a symlink; nothing was changed"
    exec 8>>"$LOCK" || die "couldn't open $(tilde "$LOCK")"
    flock -n 8 || die "another install, update or restore is running; nothing was changed"
}

# Runs that stopped part-way (no "complete" in the journal, never restored).
incomplete_runs() {
    local d
    [[ -d $BACKUPS && ! -L $BACKUPS ]] || return 0
    for d in "$BACKUPS"/*/; do
        d=${d%/}
        [[ -f $d/journal.tsv ]] || continue
        grep -qx complete "$d/journal.tsv" && continue
        [[ -e $d/restored ]] && continue
        printf '%s\n' "$d"
    done
}

check_incomplete() {
    local runs
    runs=$(incomplete_runs)
    [[ -z $runs ]] && return 0
    warn "an earlier run stopped part-way; undo it first with:"
    while IFS= read -r d; do warn "  $SRC_DIR/install.sh --restore $d"; done <<<"$runs"
    warn "(or, if you've sorted it out yourself, remove its folder)"
    ((DRY)) || die "nothing was changed"
}

# ── The dependency manifest ──────────────────────────────────────────────────

declare -A PKG_GROUP=() PKG_SOURCE=()
PKG_ORDER=()
read_manifest() {
    local n=0 line type group name source extra
    [[ -f $MANIFEST && ! -L $MANIFEST ]] || die "the dependency manifest is missing: $MANIFEST"
    while IFS= read -r line || [[ -n $line ]]; do
        n=$((n + 1))
        line=${line%%#*}
        [[ $line =~ ^[[:space:]]*$ ]] && continue
        type= group= name= source= extra=
        read -r type group name source extra <<<"$line"
        [[ $type == pkg && -n $source && -z $extra ]] || die "$MANIFEST:$n: not a 'pkg GROUP NAME SOURCE' line"
        case $group in base | hyprland | niri | extras | shell | optional) ;; *) die "$MANIFEST:$n: unknown group $group" ;; esac
        [[ $name =~ ^[a-z0-9@_+][a-z0-9@._+-]*$ ]] || die "$MANIFEST:$n: not a package name: $name"
        case $source in official | aur) ;; *) die "$MANIFEST:$n: unknown source $source" ;; esac
        [[ $source == aur && $group != optional ]] && die "$MANIFEST:$n: only optional packages may come from the AUR"
        [[ -n ${PKG_GROUP[$name]-} ]] && die "$MANIFEST:$n: $name is listed twice"
        PKG_GROUP[$name]=$group
        PKG_SOURCE[$name]=$source
        PKG_ORDER+=("$name")
    done <"$MANIFEST"
    ((${#PKG_ORDER[@]})) || die "the dependency manifest lists no packages"
}

# ── The font manifest ────────────────────────────────────────────────────────

FONT_FILE=() # the names they're installed as, and for each: its URL, size,
FONT_URL=()  # SHA-256 and licence
FONT_SIZE=()
FONT_SUM=()
FONT_LICENCE=()
read_fonts() {
    local n=0 line type a b c rest size sum file path family url
    declare -A src=() seen=()
    [[ -f $FONTS && ! -L $FONTS ]] || die "the font manifest is missing: $FONTS"
    while IFS= read -r line || [[ -n $line ]]; do
        n=$((n + 1))
        line=${line%%#*}
        [[ $line =~ ^[[:space:]]*$ ]] && continue
        type= a= b= c= rest=
        read -r type a b c rest <<<"$line"
        case $type in
            source)
                [[ -n $c && -z $rest ]] || die "$FONTS:$n: not a 'source NAME REPOSITORY COMMIT' line"
                [[ $a =~ ^[a-z0-9-]+$ && -z ${src[$a]-} ]] || die "$FONTS:$n: not a new source name: $a"
                [[ $b =~ ^https://raw\.githubusercontent\.com/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] ||
                    die "$FONTS:$n: not a GitHub raw-file address: $b"
                [[ $c =~ ^[0-9a-f]{40}$ ]] || die "$FONTS:$n: not a full commit SHA: $c"
                src[$a]=$b/$c ;;
            font)
                size=$c sum= file= path= family=
                read -r sum file path family <<<"$rest"
                [[ -n $family ]] || die "$FONTS:$n: not a 'font SOURCE LICENCE SIZE SHA256 FILE PATH FAMILY' line"
                [[ -n ${src[$a]-} ]] || die "$FONTS:$n: unknown source $a"
                case $b in OFL-1.1 | Apache-2.0) ;; *) die "$FONTS:$n: unknown licence $b" ;; esac
                [[ $size =~ ^[1-9][0-9]{0,8}$ ]] || die "$FONTS:$n: not a size: $size"
                [[ $sum =~ ^[0-9a-f]{64}$ ]] || die "$FONTS:$n: not a SHA-256: $sum"
                [[ $path =~ ^[A-Za-z0-9][][A-Za-z0-9.,_/-]*\.ttf$ && $path != *..* && $path != *//* ]] ||
                    die "$FONTS:$n: not a plain path to a .ttf: $path"
                [[ $file == - ]] && file=${path##*/}
                [[ $file =~ ^[A-Za-z0-9][][A-Za-z0-9.,_-]*\.ttf$ && $file != *..* ]] || die "$FONTS:$n: not a plain .ttf name: $file"
                [[ $family =~ ^[A-Za-z0-9][A-Za-z0-9\ ]*$ ]] || die "$FONTS:$n: not a family name: $family"
                [[ -z ${seen[$file]-} ]] || die "$FONTS:$n: $file is listed twice"
                seen[$file]=1
                url=${src[$a]}/$path
                url=${url//\[/%5B}
                url=${url//\]/%5D}
                FONT_FILE+=("$file") FONT_URL+=("$url") FONT_SIZE+=("$size") FONT_SUM+=("$sum") FONT_LICENCE+=("$b") ;;
            *) die "$FONTS:$n: neither a source nor a font line" ;;
        esac
    done <"$FONTS"
    ((${#FONT_FILE[@]})) || die "the font manifest lists no fonts"
}

# The packages of these groups, in the manifest's order.
manifest_pkgs() {
    local p g
    for p in "${PKG_ORDER[@]}"; do
        for g; do [[ ${PKG_GROUP[$p]} == "$g" ]] && printf '%s\n' "$p"; done
    done
}

# ── The plan ─────────────────────────────────────────────────────────────────
# Steps are planned first, reading only, then shown, then made. Each is
# TYPE, PATH, two arguments and a description, joined by $US.

ACT=()
TEXTS=()
SKIPS=()
NOTES=()
BLOCKS=()
declare -A PK=() # paths the plan creates (dir, file, link) or moves away (missing)
declare -A PK_FROM=() # planned copies and links: what their contents are
MISSING_PKGS=()
NEED_REPLACE=
FETCH=()       # the fonts to fetch: their numbers in FONT_FILE and the rest
FONTS_FAILED=0 # one didn't download or check out, so none was installed
HYPR_FRESH=0
NIRI_FRESH=0
CONFIG_BAD=    # the run whose starter its compositor refuses, or empty
UNCHECKED=()   # the starters that couldn't be checked

add_act() {
    ACT+=("$1$US$2$US$3$US$4$US$5")
    [[ $2 == "$CONFIG_HOME"/hypr/* || $2 == "$CONFIG_HOME"/niri/* || $2 == "$TARGET" ]] && PK_ANY=1
    return 0
}
PK_ANY=
skip() { SKIPS+=("$*"); }
note() { NOTES+=("$*"); }

# The nearest of a path and its folders that the plan creates or moves away.
planned_at() {
    local a=$1
    while [[ -n $a ]]; do
        [[ -n ${PK[$a]+x} ]] && { printf '%s' "$a"; return 0; }
        a=${a%/*}
    done
    return 1
}

# What is, or will be, at a path, links never followed. Inside a planned copy
# (or link) it's what its source has; inside a planned new folder, or one moved
# away, nothing yet.
kind_of() {
    local p=$1 a
    if [[ -n ${PK[$p]+x} ]]; then printf '%s' "${PK[$p]}"; return; fi
    if a=$(planned_at "$p"); then
        [[ -n ${PK_FROM[$a]-} ]] || { printf missing; return; }
        p=${PK_FROM[$a]}${p#"$a"}
    fi
    if [[ -L $p ]]; then printf link
    elif [[ -d $p ]]; then printf dir
    elif [[ -f $p ]]; then printf file
    elif [[ -e $p ]]; then printf other
    else printf missing
    fi
}

# Everything is written inside your home (the checkout included).
root_of() { printf '%s' "$HOME"; }

# Why changing PATH now isn't safe, from what's on disk alone (not the plan):
# a folder between your home and it is a symlink, not a folder, missing or
# not yours (a missing one is fine: nothing below it can be there). Nothing
# if it's safe. Checked right before every change.
parents_bad() {
    local p=$1 d=$HOME rest part
    normal_path "$p" && [[ $p == "$HOME"/* ]] || { printf '%s is outside your home folder' "$p"; return; }
    rest=${p#"$HOME"/}
    [[ $rest == */* ]] || return 0
    local -a parts
    IFS=/ read -r -a parts <<<"${rest%/*}"
    for part in "${parts[@]}"; do
        d=$d/$part
        if [[ -L $d ]]; then printf '%s is a symlink' "$(tilde "$d")"; return; fi
        # Missing: nothing below it can be there, so nothing can be followed.
        [[ -e $d ]] || return 0
        [[ -d $d ]] || { printf "%s isn't a folder" "$(tilde "$d")"; return; }
        [[ $(stat -c %u -- "$d") == "$EUID" ]] || { printf "%s isn't yours" "$(tilde "$d")"; return; }
    done
}
# safe_here PATH: stop if changing PATH isn't safe now.
safe_here() {
    local why
    why=$(parents_bad "$1")
    [[ -z $why ]] || die "$why, so $(tilde "$1") isn't changed; stopped"
}

# Why PATH can't be written safely (a folder on the way is a symlink, not a
# folder, or not yours), or nothing. Folders still missing are fine: they
# get created.
why_unsafe() {
    local p=$1 root d k
    normal_path "$p" || { printf '%s is not a plain path' "$p"; return; }
    root=$(root_of "$p")
    [[ $p == "$root"/* ]] || { printf '%s is outside %s' "$(tilde "$p")" "$(tilde "$root")"; return; }
    local -a chain=()
    d=${p%/*}
    while [[ $d != "$root" ]]; do chain=("$d" "${chain[@]}"); d=${d%/*}; done
    for d in "${chain[@]}"; do
        k=$(kind_of "$d")
        case $k in
            dir)
                planned_at "$d" >/dev/null && continue
                [[ $(stat -c %u -- "$d") == "$EUID" ]] || { printf "%s isn't yours" "$(tilde "$d")"; return; } ;;
            missing) return ;;
            link) printf '%s is a symlink' "$(tilde "$d")"; return ;;
            *) printf "%s isn't a folder" "$(tilde "$d")"; return ;;
        esac
    done
}

# plan_dir PATH: a folder, created with any missing above it.
plan_dir() {
    local p=$1 why k
    [[ $p == "$(root_of "$p")" ]] && return 0
    why=$(why_unsafe "$p")
    [[ -z $why ]] || { skip "$why: $(tilde "$p") not created"; return 1; }
    k=$(kind_of "$p")
    case $k in
        dir)
            planned_at "$p" >/dev/null || [[ $(stat -c %u -- "$p") == "$EUID" ]] || { skip "$(tilde "$p") isn't yours: left alone"; return 1; } ;;
        missing)
            [[ ${p%/*} == "$(root_of "$p")" ]] || plan_dir "${p%/*}" || return 1
            add_act dir "$p" - - "create the folder $(tilde "$p")"
            PK[$p]=dir ;;
        link) skip "$(tilde "$p") is a symlink: left alone"; return 1 ;;
        *) skip "$(tilde "$p") isn't a folder: left alone"; return 1 ;;
    esac
}

# can_write PATH HOW-TO: PATH's folders are safe (made if missing), or a
# skip saying what to do by hand.
can_write() {
    local p=$1 howto=$2 why
    why=$(why_unsafe "$p")
    [[ -z $why ]] || { skip "$why, so $(tilde "$p") is left alone${howto:+; $howto}"; return 1; }
    plan_dir "${p%/*}" || { [[ -n $howto ]] && skip "so $(tilde "$p") is left alone; $howto"; return 1; }
}

# New files, links and folders: only where nothing is (not even a link).
plan_copy() { # SRC DEST MODE DESC HOWTO
    [[ $(kind_of "$2") == missing ]] || return 0
    can_write "$2" "${5-}" || return 1
    add_act copy "$2" "$1" "$3" "$4"
    PK[$2]=file
}
plan_text() { # DEST TEXT MODE DESC HOWTO
    [[ $(kind_of "$1") == missing ]] || return 0
    can_write "$1" "${5-}" || return 1
    TEXTS+=("$2")
    add_act text "$1" $((${#TEXTS[@]} - 1)) "$3" "$4"
    PK[$1]=file
}
plan_fetch() { # FONT-NUMBER DEST DESC
    [[ $(kind_of "$2") == missing ]] || return 0
    can_write "$2" "" || return 1
    add_act fetch "$2" "$1" 644 "$3"
    PK[$2]=file
}
plan_link() { # TARGET DEST DESC HOWTO
    [[ $(kind_of "$2") == missing ]] || return 0
    can_write "$2" "${4-}" || return 1
    add_act link "$2" "$1" - "$3"
    PK[$2]=link
    PK_FROM[$2]=$1
}
plan_tree() { # SRC DEST DESC
    can_write "$2" "" || return 1
    add_act tree "$2" "$1" - "$3"
    PK[$2]=dir
    PK_FROM[$2]=$1
}
# Changes to existing files: only regular files, never through a link.
modifiable() { # PATH HOW-TO
    local why k
    k=$(kind_of "$1")
    [[ $k == file ]] && ! planned_at "$1" >/dev/null || { skip "$(tilde "$1") is a symlink or not a file, so it's left alone${2:+; $2}"; return 1; }
    why=$(why_unsafe "$1")
    [[ -z $why ]] || { skip "$why, so $(tilde "$1") is left alone${2:+; $2}"; return 1; }
}
plan_append() { # DEST TEXT DESC HOWTO
    modifiable "$1" "${4-}" || return 1
    TEXTS+=("$2")
    add_act append "$1" $((${#TEXTS[@]} - 1)) - "$3"
}
plan_replace_text() { # DEST TEXT DESC
    modifiable "$1" "" || return 1
    TEXTS+=("$2")
    add_act replace_text "$1" $((${#TEXTS[@]} - 1)) - "$3"
}
plan_remove() { # PATH DESC
    modifiable "$1" "" || return 1
    add_act remove "$1" - - "$2"
    PK[$1]=missing
}
plan_run() { # WHAT ARG DESC
    add_act run "-" "$1" "$2" "$3"
}

# ── Planning each part ──────────────────────────────────────────────────────

plan_packages() {
    local -a want missing
    local groups=(base) out rc=0
    ((ON_HYPR)) && groups+=(hyprland)
    ((ON_NIRI)) && groups+=(niri)
    ((EXTRAS)) && groups+=(extras)
    mapfile -t want < <(manifest_pkgs "${groups[@]}")
    # quickshell and quickshell-git conflict; keep whichever is already installed
    command -v qs >/dev/null || mapfile -t -O "${#want[@]}" want < <(manifest_pkgs shell)

    if ! command -v pacman >/dev/null; then
        ((DEPS)) && die "pacman not found: this installer targets Arch Linux (--no-deps sets up the config alone)"
        note "pacman not found: no packages checked"
        return
    fi
    out=$(pacman -T -- "${want[@]}") || rc=$?
    case $rc in
        0) missing=() ;;
        127) mapfile -t missing <<<"$out" ;;
        *) die "pacman couldn't check which packages are installed (exit $rc)" ;;
    esac
    if ((${#missing[@]} == 0)); then
        note "all ${#want[@]} packages are installed already: pacman isn't needed"
        return
    fi
    if ! ((DEPS)); then
        note "not installed (--no-deps): ${missing[*]}"
        return
    fi
    MISSING_PKGS=("${missing[@]}")
    plan_run packages - "install ${#missing[@]} packages with pacman, once a check finds no pending updates: ${missing[*]}"
}

# The fonts not there yet: one step downloads and checks them all, then one
# each puts them in place. A file of the same name is yours, whatever's in it.
plan_fonts() {
    ((DEPS)) || return 0
    local i dest why bytes=0
    local -a kept=()
    for i in "${!FONT_FILE[@]}"; do
        dest=$FONT_DIR/${FONT_FILE[i]}
        case $(kind_of "$dest") in
            missing) ;;
            file)
                [[ $(sha "$dest" 2>/dev/null) == "${FONT_SUM[i]}" ]] || kept+=("${FONT_FILE[i]}")
                continue ;;
            *) kept+=("${FONT_FILE[i]}"); continue ;;
        esac
        # Icons: any installed copy of the family does.
        [[ ${FONT_FILE[i]} == MaterialSymbolsRounded.ttf ]] && fc-list -q 'Material Symbols Rounded' 2>/dev/null && continue
        FETCH+=("$i")
        bytes=$((bytes + FONT_SIZE[i]))
    done
    ((${#kept[@]} == 0)) ||
        note "kept in $(tilde "$FONT_DIR"), though not the same as this version's: ${kept[*]} (to have this version's, move them away and run this again)"
    ((${#FETCH[@]})) || return 0
    why=$(why_unsafe "$FONT_DIR/x")
    if [[ -n $why ]]; then
        skip "$why, so the ${#FETCH[@]} missing fonts aren't installed; without them the desktop themes and icons fall back to other type"
        FETCH=()
        return 0
    fi
    plan_run fonts - "download ${#FETCH[@]} fonts ($(((bytes + 500000) / 1000000)) MB) and check them all; if one fails, none is installed"
    for i in "${FETCH[@]}"; do
        plan_fetch "$i" "$FONT_DIR/${FONT_FILE[i]}" "install the font ${FONT_FILE[i]} (${FONT_LICENCE[i]})" || true
    done
    plan_run fccache "$FONT_DIR" "refresh the font cache for $(tilde "$FONT_DIR")"
}

# What's at a path, in words.
describe() {
    if [[ -L $1 ]]; then
        if [[ -e $1 ]]; then printf 'a symlink to %s' "$(readlink -- "$1")"; else printf 'a symlink to %s, which is missing' "$(readlink -- "$1")"; fi
    elif [[ -d $1 ]]; then printf 'a folder'
    else printf 'a file'
    fi
}

plan_config() {
    if [[ -L $TARGET && $(readlink -- "$TARGET") == "$SRC_DIR" ]] || [[ $TARGET == "$SRC_DIR" ]]; then
        note "the config already lives at $(tilde "$TARGET")"
        return 0
    fi
    plan_dir "$CONFIG_HOME" || die "${SKIPS[-1]}, so $(tilde "$TARGET") can't be set up safely; nothing was changed"
    if [[ -e $TARGET || -L $TARGET ]]; then
        NEED_REPLACE="$(tilde "$TARGET") is $(describe "$TARGET")"
        if ((ASSUME_YES && !REPLACE)); then
            BLOCKS+=("$NEED_REPLACE: run again with --replace-existing to replace it (it's moved into the backup folder)")
        fi
        local what="move $(tilde "$TARGET") ($(describe "$TARGET")) into the backup folder"
        [[ -L $TARGET ]] && what+=" (only the link: what it points to is left alone)"
        add_act move "$TARGET" - - "$what"
        PK[$TARGET]=missing
    fi
    if [[ $MODE == link ]]; then
        plan_link "$SRC_DIR" "$TARGET" "link $(tilde "$TARGET") -> $(tilde "$SRC_DIR")" || die "can't link $(tilde "$TARGET")"
    else
        plan_tree "$SRC_DIR" "$TARGET" "copy $(tilde "$SRC_DIR") to $(tilde "$TARGET")" || die "can't copy to $(tilde "$TARGET")"
    fi
}

# Where the shell's own files are: the checkout for a link, the copy otherwise.
config_root() { if [[ $MODE == link ]]; then printf '%s' "$SRC_DIR"; else printf '%s' "$TARGET"; fi; }

# The shell's runtime state (bar layout, desktop theme, widgets, colours, …)
# isn't tracked: each install keeps its own, starting from defaults/.
plan_state() {
    local src rel root mode
    root=$(config_root)
    while IFS= read -r -d '' src; do
        rel=${src#"$SRC_DIR/defaults/"}
        mode=644
        # It's for your Spotify cookie: only yours to read
        [[ $rel == lyrics.json ]] && mode=600
        plan_copy "$src" "$root/$rel" "$mode" "create $rel from defaults/" || true
    done < <(find "$SRC_DIR/defaults" -type f -print0 | sort -z)
}

# Compositor configs are yours. A starter is installed only where a compositor
# has no config folder yet, or an empty one. If there's anything in it, even
# without a main config, it's taken for yours: nothing in it is created,
# changed or replaced, by a first install, a reinstall or an upgrade.
#
# compositor_fresh NAME DIR REFERENCE START FILE...: whether DIR is missing or
# empty, and can be written to. If not, says why and what to do by hand,
# naming the first of FILEs (the main configs) that's there.
compositor_fresh() {
    local name=$1 dir=$2 ref=$TARGET/references/$3 start=$4 f why have
    shift 4
    for f; do
        [[ -e $dir/$f || -L $dir/$f ]] || continue
        [[ $f == hyprland.conf ]] && start='exec-once = qs'
        skip "$name: $(tilde "$dir/$f") is there already ($(describe "$dir/$f")), so nothing in $(tilde "$dir") is created or changed. If your config doesn't start the shell yet, add: $start. Optional keys to copy: $(tilde "$ref")"
        return 1
    done
    why=$(why_unsafe "$dir/$1")
    [[ -z $why ]] || { skip "$name: $why, so nothing in $(tilde "$dir") is created or changed. Optional keys to copy: $(tilde "$ref")"; return 1; }
    [[ -e $dir ]] || return 0
    have=$(find "$dir" -mindepth 1 -maxdepth 1 -printf '%f\n' 2>/dev/null | LC_ALL=C sort | head -n 3 | tr '\n' ' ') || have="files that can't be listed "
    [[ -z $have ]] && return 0
    skip "$name: $(tilde "$dir") has files already (${have% }) but no main config, so nothing in it is created or changed. To get the starter, move that folder away and run this again; or copy it from $(tilde "$REPO_DIR")/dotfiles-defaults"
    return 1
}
# old_keys FILE: says so if FILE is an earlier version's, which had keys.
old_keys() {
    grep -qsE '(launcherWindow toggle|"launcherWindow" "toggle")' "$1" || return 0
    note "$(tilde "$1") is from an earlier version and still binds the shell's old keys: it's kept as it is; to stop using them, delete the binds in it yourself"
}
# (An earlier version had matugen write niri's colours into ~/.config/niri.)
old_colours() {
    grep -qsE '^[[:space:]]*include .*"(\./)?colors\.kdl"' "$1" || return 0
    note "$(tilde "$1") includes colors.kdl, which isn't updated any more: nothing is written to $(tilde "${1%/*}"). To have niri's colours follow the wallpaper again, include \"~/.config/nirvana-shell/niri-colors.kdl\" there instead (see $(tilde "$TARGET")/references/niri.kdl)"
}
plan_compositors() {
    if ((HYPR && ON_HYPR)); then
        [[ -f $REPO_DIR/hypr/quickshell.lua ]] || die "the repo is missing hypr/quickshell.lua"
        grep -qs '^require("quickshell")' "$REPO_DIR/dotfiles-defaults/hypr/hyprland.lua" ||
            die "the starter hyprland.lua doesn't require quickshell"
        # hyprland.conf too: Hyprland prefers hyprland.lua, so a new one would hide it.
        if compositor_fresh Hyprland "$CONFIG_HOME/hypr" hyprland.lua \
            'hl.on("hyprland.start", function() hl.exec_cmd("qs") end)' hyprland.lua hyprland.conf quickshell.lua; then HYPR_FRESH=1
        else old_keys "$CONFIG_HOME/hypr/quickshell.lua"; fi
    fi
    if ((NIRI && ON_NIRI)); then
        [[ -f $REPO_DIR/niri/quickshell.kdl ]] || die "the repo is missing niri/quickshell.kdl"
        grep -qs '^include "quickshell.kdl"' "$REPO_DIR/dotfiles-defaults/niri/config.kdl" ||
            die "the starter config.kdl doesn't include quickshell.kdl"
        if compositor_fresh niri "$CONFIG_HOME/niri" niri.kdl \
            'spawn-at-startup "qs"' config.kdl quickshell.kdl; then NIRI_FRESH=1
        else old_keys "$CONFIG_HOME/niri/quickshell.kdl"; old_colours "$CONFIG_HOME/niri/quickshell.kdl"; fi
    fi
}

# Files outside quickshell/, from the repo's dotfiles-defaults/: the starters,
# for the compositors above, and colours for apps that have no config folder
# yet. Never touched again once they're there.
plan_dotfiles() {
    local base=$REPO_DIR/dotfiles-defaults src rel dest
    [[ -d $base ]] || return 0
    while IFS= read -r -d '' src; do
        rel=${src#"$base/"}
        dest=$CONFIG_HOME/$rel
        case $rel in
            hypr/*) ((HYPR_FRESH)) || continue ;;
            niri/*) ((NIRI_FRESH)) || continue ;;
            *) [[ -e $CONFIG_HOME/${rel%%/*} || -L $CONFIG_HOME/${rel%%/*} ]] && continue ;;
        esac
        if [[ -L $dest && ! -e $dest ]]; then
            skip "$(tilde "$dest") is a symlink to a missing file ($(readlink -- "$dest")), so it's left alone; to use the starter, copy $(tilde "$src") there yourself"
            continue
        fi
        plan_copy "$src" "$dest" 644 "create $(tilde "$dest") from dotfiles-defaults/" \
            "to use the starter, copy $(tilde "$src") there yourself" || true
    done < <(find "$base" -type f -print0 | sort -z)
}

# matugen makes the shell's colours with a config of the shell's own
# (scripts/matugen-shell runs it), so yours, in ~/.config/matugen, is neither
# changed nor run. If it's a symlink, it's yours too: left alone.
MATUGEN_CONF=$CONFIG_HOME/nirvana-shell/matugen.toml
MATUGEN_ADD=
# matugen_template NAME INPUT OUTPUT: register a template in it (all of them
# added in one step, by plan_matugen).
matugen_template() {
    [[ $(kind_of "$MATUGEN_CONF") == file ]] && grep -qs "^\[templates\.$1\]" "$MATUGEN_CONF" && return 0
    MATUGEN_ADD+=$(printf '\n[templates.%s]\ninput_path  = "%s"\noutput_path = "%s"\n' "$1" "$2" "$3")$'\n'
}
plan_matugen() {
    local add= yours=$CONFIG_HOME/matugen/config.toml
    [[ ! -e $yours && ! -L $yours ]] ||
        note "$(tilde "$yours") is yours: the shell doesn't change or run it; to have your own templates follow the wallpaper, see $(tilde "$TARGET")/references/matugen.toml"
    if [[ $(kind_of "$MATUGEN_CONF") == link ]]; then
        note "the shell's colours use the matugen config you linked at $(tilde "$MATUGEN_CONF")"
        return 0
    fi
    # matugen 4 refuses a config without a [config] table ("missing field
    # `config`"), even for --dry-run, which leaves the picker's cards grey
    # and every wallpaper change uncoloured.
    if ! { [[ $(kind_of "$MATUGEN_CONF") == file ]] && grep -qs '^\[config\]' "$MATUGEN_CONF"; }; then add=$'\n[config]\n'; fi
    add+=$MATUGEN_ADD
    [[ -n $add ]] || return 0
    case $(kind_of "$MATUGEN_CONF") in
        missing) plan_text "$MATUGEN_CONF" "# The shell's own matugen config: makes its colours from the wallpaper.
# To add templates of yours, see references/matugen.toml in the shell's folder.
$add" 644 "create $(tilde "$MATUGEN_CONF"), the shell's own matugen config" \
            "put these in it yourself:$add" || true ;;
        *) plan_append "$MATUGEN_CONF" "$add" "add the shell's templates to $(tilde "$MATUGEN_CONF")" \
            "add these to it yourself:$add" || true ;;
    esac
}

plan_helpers() {
    local d
    for d in "$HOME/Pictures/wallpapers" "$HOME/Pictures/avatars" "$HOME/Pictures/screenshots" \
        "$HOME/Videos/recordings" "$HOME/.cache/quickshell" "$DATA_DIR" "$BIN_DIR"; do
        plan_dir "$d" || true
    done
    plan_state
    plan_compositors
    plan_dotfiles

    local link=$BIN_DIR/setwall want=$TARGET/scripts/setwall
    if [[ -L $link && $(readlink -- "$link") == "$want" ]]; then
        :
    elif [[ -e $link || -L $link ]]; then
        skip "$(tilde "$link") is there already ($(describe "$link")), so it's left alone; the shell's setwall is $(tilde "$want")"
    else
        plan_link "$want" "$link" "link $(tilde "$link") -> $(tilde "$want")" "link it yourself: ln -s $want $link" || true
    fi
    [[ :$PATH: == *":$BIN_DIR:"* ]] || note "$(tilde "$BIN_DIR") is not on your PATH"

    matugen_template quickshell "$(tilde "$TARGET")/scripts/matugen/quickshell.json.hbs" "$(tilde "$TARGET")/colors/Colors.json"
}

# With the starters: hypr/quickshell.lua (blur, animations and scale) next to
# hyprland.lua, which loads it.
plan_hypr() {
    plan_copy "$REPO_DIR/hypr/quickshell.lua" "$CONFIG_HOME/hypr/quickshell.lua" 644 \
        "copy hypr/quickshell.lua (blur, animations, scale) to $(tilde "$CONFIG_HOME/hypr")" || true
}

# And niri/quickshell.kdl next to config.kdl, which includes it. That takes in
# the wallpaper's colours, which matugen writes to the shell's own folder,
# never to ~/.config/niri; a config of yours can include the same file.
plan_niri() {
    plan_copy "$REPO_DIR/niri/quickshell.kdl" "$CONFIG_HOME/niri/quickshell.kdl" 644 \
        "copy niri/quickshell.kdl (the wallpaper's colours) to $(tilde "$CONFIG_HOME/niri")" || true
}
plan_niri_colours() {
    local own=$CONFIG_HOME/nirvana-shell/templates/niri.kdl
    plan_copy "$REPO_DIR/matugen/templates/niri.kdl" "$own" 644 "install the shell's matugen template for niri's colours" || return 0
    matugen_template niri "$(tilde "$own")" "$(tilde "$CONFIG_HOME")/nirvana-shell/niri-colors.kdl"
}

plan_ipc() {
    local out
    out=$(config_root)/ipc-commands.json
    case $(kind_of "$out") in
        missing | file) ;;
        *) skip "$(tilde "$out") is a symlink or not a file: the notes drawer's IPC list isn't generated"; return ;;
    esac
    [[ -z $(why_unsafe "$out") ]] || { skip "$(why_unsafe "$out"): the notes drawer's IPC list isn't generated"; return; }
    # Only when missing, or older than what it's made from (the shell's files
    # and the key files).
    if [[ -f $out && -z ${PK_ANY-} ]] && [[ -z $(find "$SRC_DIR" "$REPO_DIR/hypr" "$REPO_DIR/niri" "$CONFIG_HOME/hypr" "$CONFIG_HOME/niri" \
        -newer "$out" \( -name '*.qml' -o -name '*.lua' -o -name '*.kdl' -o -name '*.py' \) -print -quit 2>/dev/null) ]]; then
        return 0
    fi
    plan_run ipc "$out" "generate the notes drawer's IPC list, $(tilde "$out")"
}

plan_github() {
    local file=$DATA_DIR/github.json user=$GITHUB_USER text
    if ! ((GITHUB_SET)); then
        [[ -e $file || -L $file ]] && { note "the GitHub widget is set up already ($(tilde "$file"))"; return; }
        if ((DRY)); then
            note "would ask for a GitHub username for the contributions widget"
            return
        fi
        ((ASSUME_YES)) || read -rp "GitHub username for the contributions widget (blank to disable): " user || user=
    fi
    [[ -z $user || $user =~ ^[A-Za-z0-9-]+$ ]] || die "invalid GitHub username: $user"
    text=$(printf '{\n    "username": "%s"\n}\n' "$user")$'\n'
    case $(kind_of "$file") in
        missing) plan_text "$file" "$text" 644 "set the GitHub widget to ${user:-disabled}" || true ;;
        file) [[ $(cat -- "$file"; echo x) == "${text}x" ]] || plan_replace_text "$file" "$text" "set the GitHub widget to ${user:-disabled}" || true ;;
        *) skip "$(tilde "$file") is a symlink or not a file: the GitHub widget isn't set" ;;
    esac
}

plan_venvs() {
    ((EXTRAS)) || return 0
    local entry dir pkgs
    for entry in "${VENVS[@]}"; do
        dir=${entry%%:*}
        pkgs=${entry#*:}
        if [[ -e $dir || -L $dir ]]; then
            skip "$(tilde "$dir") exists, so it's left alone; to update it yourself: $dir/bin/pip install --upgrade $pkgs"
            continue
        fi
        can_write "$dir" "create it yourself: python3 -m venv $dir && $dir/bin/pip install $pkgs" || continue
        plan_run venv "$dir" "create the Python venv $(tilde "$dir") with $pkgs"
        PK[$dir]=dir
    done
}

# ── Showing it ───────────────────────────────────────────────────────────────

show_plan() {
    local rec type path a b desc i=0
    printf '\nThe plan:\n'
    if ((${#ACT[@]} == 0)); then
        printf '  nothing to change\n'
    fi
    for rec in "${ACT[@]}"; do
        IFS=$US read -r type path a b desc <<<"$rec"
        i=$((i + 1))
        printf '  %3d. %s\n' "$i" "$desc"
    done
    if ((${#SKIPS[@]})); then
        printf '\nLeft for you:\n'
        printf '  -  %s\n' "${SKIPS[@]}"
    fi
    if ((${#NOTES[@]})); then
        printf '\nNotes:\n'
        printf '  -  %s\n' "${NOTES[@]}"
    fi
    if ((${#ACT[@]})); then
        printf '\nEach step is written to a journal before it is made, with a copy of what it\n'
        printf 'changes, in a new folder in %s; --restore undoes them.\n' "$(tilde "$BACKUPS")"
    fi
    if ((${#BLOCKS[@]})); then
        printf '\nCan'"'"'t go ahead:\n'
        printf '  -  %s\n' "${BLOCKS[@]}"
    fi
    printf '\n'
}

# ── Making it ────────────────────────────────────────────────────────────────

RUN=
RUN_ID=
JOURNAL=

# Test seams: NIRVANA_TEST_INTERRUPT=ID:PHASE kills this run at that point,
# as a power cut would; NIRVANA_TEST_FAIL=WHAT:ID makes that operation fail.
seam() { [[ ${NIRVANA_TEST_INTERRUPT-} == "$1:$2" ]] && kill -KILL $$; return 0; }
# NIRVANA_TEST_PAUSE=ID:PHASE stops the run there (SIGSTOP) until it's continued.
pause() { [[ ${NIRVANA_TEST_PAUSE-} == "$1:$2" ]] && kill -STOP $$; return 0; }
test_fail() { [[ ${NIRVANA_TEST_FAIL-} == "$1:$2" ]]; }

start_run() {
    [[ -n $RUN ]] && return 0
    local name
    name=$(date -u +%Y%m%dT%H%M%SZ)
    RUN=$(mktemp -d -- "$BACKUPS/$name-XXXXXX" 2>/dev/null) && ! test_fail backupdir 0 ||
        { RUN=; die "couldn't create a backup folder in $(tilde "$BACKUPS"); nothing was changed"; }
    chmod 700 -- "$RUN"
    RUN_ID=${RUN##*/}
    JOURNAL=$RUN/journal.tsv
    mkdir -m 700 -- "$RUN/files" "$RUN/moved" "$RUN/new" || die "couldn't set up $(tilde "$RUN"); nothing was changed"
    {
        printf '#nirvana-shell-journal\t1\n'
        printf '#created\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
        printf '#installer\t%s\t%s\n' "$(rev)" "$(sha "$SRC_DIR/install.sh")"
        printf '#source\t%s\n' "$SRC_DIR"
        printf '#home\t%s\n' "$HOME"
        printf '#options\t%s\n' "$(printf '%q ' "${ORIG_ARGS[@]}" | tr '\t\n' '  ')"
    } >"$JOURNAL" || die "couldn't write the journal in $(tilde "$RUN"); nothing was changed"
    sync_file "$JOURNAL"
    # The starters it installs, until their compositors accept them (see
    # check_starters): before the first change, so that stopping at any point
    # leaves it.
    if ((HYPR_FRESH || NIRI_FRESH)); then
        printf '%s' "$( ((HYPR_FRESH)) && echo hyprland; ((NIRI_FRESH)) && echo niri )"$'\n' >"$RUN/unchecked" && sync_file "$RUN/unchecked" ||
            die "couldn't write to $(tilde "$RUN"); nothing was changed"
    fi
    cat >"$RUN/RESTORE.txt" <<EOF
This folder holds what Nirvana Shell's installer changed in one run, and the
copies it made first. To see what undoing it would do, then to undo it:

    $SRC_DIR/install.sh --restore $RUN --dry-run
    $SRC_DIR/install.sh --restore $RUN

Quit the shell first: it isn't undone while that runs. Restoring puts back
the files this run changed, moves back what it moved aside, and removes what
it created. The shell's own settings and colours that have changed since (all
of them, and its notes, if it was copied rather than linked) aren't removed
but moved into this folder, to archive/. If you've changed anything else of
it, or a newer run isn't undone yet, it stops before changing anything, and
says which. It doesn't uninstall packages, and doesn't undo git updates (git
log and git reflog in the checkout show those).
EOF
}

jrnl() {
    local IFS=$'\t'
    printf '%s\n' "$*" >>"$JOURNAL" && ! test_fail journal "${2-}" ||
        die "couldn't write the journal in $(tilde "$RUN"); stopped"
    sync_file "$JOURNAL"
}

# new_temp PATH ID [-d]: a new temporary file (or folder) next to PATH, for
# new content to be written to, then renamed over it. mktemp creates it
# exclusively (never opening anything already there), and it's journaled as
# this run's, with its state, before anything is written to it; once filled,
# it's journaled again with that state. Restore removes only those. In $TMP.
new_temp() {
    TMP=$(mktemp ${3-} -- "${1%/*}/.${1##*/}.nirvana-XXXXXXXX") ||
        die "couldn't create a temporary file next to $(tilde "$1"); stopped"
    jrnl temp "$2" "$TMP" "$(state_of "$TMP")"
}

# Content for a new or changed file. A changed file's original comes first:
# its state, a copy of it in the run's folder, the copy checked against it,
# and the original checked again; what's written is made from that copy. The
# step is journaled, the new content written to a new temporary file, and the
# original checked once more right before that's renamed over it.
content_step() {
    local id=$1 type=$2 path=$3 a=$4 b=$5 new mode before=missing after backup=- tmp
    new=$RUN/new/$id
    [[ $type == fetch ]] && new=$RUN/fonts/${FONT_FILE[a]}
    safe_here "$path"
    case $type in
        copy | text | fetch)
            [[ -e $path || -L $path ]] && die "$(tilde "$path") appeared while installing; stopped before changing it" ;;
        *)
            [[ -f $path && ! -L $path ]] || die "$(tilde "$path") changed while installing; stopped before changing it"
            before=$(state_of "$path")
            pause "$id" read
            backup=files/$id
            cp -p -- "$path" "$RUN/$backup" && ! test_fail backup "$id" ||
                die "couldn't back up $(tilde "$path"); stopped before changing it"
            [[ $(state_of "$RUN/$backup") == "$before" ]] ||
                die "the backup of $(tilde "$path") doesn't match it (it changed just then?); stopped before changing it"
            [[ $(state_of "$path") == "$before" ]] ||
                die "$(tilde "$path") changed while it was backed up; stopped before changing it"
            sync_file "$RUN/$backup"
            mode=${before#file:}
            mode=${mode%%:*} ;;
    esac
    case $type in
        copy) cp -- "$a" "$new" && mode=$b ;;
        replace) cp -- "$a" "$new" ;;
        text) printf '%s' "${TEXTS[a]}" >"$new" && mode=$b ;;
        replace_text) printf '%s' "${TEXTS[a]}" >"$new" ;;
        append) { cat -- "$RUN/$backup" && printf '%s' "${TEXTS[a]}"; } >"$new" ;;
        # Downloaded and checked already (fetch_fonts), and checked again below.
        fetch) [[ -f $new && ! -L $new ]] && mode=$b ;;
    esac || die "couldn't prepare $(tilde "$path"); stopped before changing it"
    chmod "$mode" -- "$new"
    after=$(state_of "$new")
    pause "$id" prepared
    [[ $type != fetch || $after == "file:$mode:${FONT_SUM[a]}" ]] ||
        die "the downloaded ${FONT_FILE[a]} has changed since it was checked; stopped before installing it"
    jrnl intent "$id" "$type" "$path" "$before" "$after" "$backup"
    seam "$id" intent
    new_temp "$path" "$id"
    tmp=$TMP
    { [[ -f $tmp && ! -L $tmp ]] && cat -- "$new" >"$tmp" && chmod "$mode" -- "$tmp" && [[ $(state_of "$tmp") == "$after" ]]; } ||
        { rm -f -- "$tmp"; die "couldn't write $(tilde "$path"); stopped (it's unchanged)"; }
    jrnl temp "$id" "$tmp" "$after"
    seam "$id" temp
    # Right before the rename: its folders, and that it's as it was.
    [[ -z $(parents_bad "$path") ]] || { rm -f -- "$tmp"; safe_here "$path"; }
    case $type in
        copy | text | fetch)
            [[ -e $path || -L $path ]] && { rm -f -- "$tmp"; die "$(tilde "$path") appeared while installing; stopped"; }
            # No-clobber: never over something that appeared just now.
            mv -Tn -- "$tmp" "$path" 2>/dev/null
            [[ ! -e $tmp && ! -L $tmp ]] || { rm -f -- "$tmp"; die "$(tilde "$path") appeared while installing; stopped"; } ;;
        *)
            [[ $(state_of "$path") == "$before" ]] || { rm -f -- "$tmp"; die "$(tilde "$path") changed while installing; stopped (it's unchanged)"; }
            mv -T -- "$tmp" "$path" || { rm -f -- "$tmp"; die "couldn't put $(tilde "$path") in place; stopped"; } ;;
    esac
    seam "$id" placed
    [[ $(state_of "$path") == "$after" ]] || die "$(tilde "$path") isn't as written; stopped"
    jrnl done "$id" ok
    # The download was only on its way here: the journal has the font's path
    # and checksum, and undoing this step only removes it, so nothing needs it.
    if [[ $type == fetch ]]; then rm -f -- "$new"; fi
}

# Download every font in FETCH into the run's own folder, checking each one's
# size and SHA-256. Fails at the first that doesn't download or match.
fetch_fonts() {
    local i n=0 f got
    mkdir -m 700 -- "$RUN/fonts" || die "couldn't set up $(tilde "$RUN/fonts"); stopped"
    for i in "${FETCH[@]}"; do
        n=$((n + 1))
        f=$RUN/fonts/${FONT_FILE[i]}
        info "  $n of ${#FETCH[@]}: ${FONT_FILE[i]}"
        # -q, first: your ~/.curlrc isn't read, so it can't turn certificate
        # checks off or redirects on. Nothing past its size; at most 10 minutes
        # a try, less if it stalls, and no new try after 2 minutes.
        if ! curl -q -fsS --proto '=https' --connect-timeout 20 --max-time 600 --speed-limit 1000 --speed-time 30 \
            --retry 2 --retry-max-time 120 --max-filesize "${FONT_SIZE[i]}" -o "$f" -- "${FONT_URL[i]}"; then
            warn "couldn't download ${FONT_FILE[i]} from ${FONT_URL[i]}"
            return 1
        fi
        if [[ ! -f $f || -L $f ]]; then warn "downloading ${FONT_FILE[i]} gave no file"; return 1; fi
        got=$(stat -c %s -- "$f")
        if [[ $got != "${FONT_SIZE[i]}" ]]; then
            warn "${FONT_FILE[i]} is $got bytes, not the ${FONT_SIZE[i]} it should be"
            return 1
        fi
        got=$(sha "$f")
        if [[ $got != "${FONT_SUM[i]}" ]]; then
            warn "${FONT_FILE[i]} isn't the file it should be (SHA-256 $got, not ${FONT_SUM[i]})"
            return 1
        fi
        seam fonts "$n"
    done
}

# The pending-update check before installing packages. pacman installs from
# your local package databases, so they and your installed packages must both
# match the mirrors: checkupdates (with a fresh copy of the databases) must
# find nothing to upgrade, and pacman must pick the same packages and versions
# from your databases as from the fresh ones. Anything else stops it, before
# changing anything.
package_check() {
    local db out err rc=0 mine fresh upgrade="upgrade your system fully with your distribution's updater (on plain Arch, a full pacman upgrade), then run this again"
    command -v checkupdates >/dev/null ||
        die "can't check for pending updates: checkupdates (pacman-contrib) isn't installed; $upgrade, after adding pacman-contrib. Nothing was changed"
    db=$(mktemp -d) || die "no temporary folder"
    out=$db.out err=$db.err
    CHECKUPDATES_DB=$db checkupdates >"$out" 2>"$err" || rc=$?
    # As in Patch B's checks: "no updates" is exit 2 with nothing said at all;
    # updates are exit 0 with records and no errors; anything else is a
    # failed check.
    local said=
    if ((rc == 2)) && [[ -s $out || -s $err ]]; then rc=1 said=", an answer of no updates with output"; fi
    if ((rc == 0)) && [[ ! -s $out || -s $err ]]; then rc=1 said=", an answer of updates without a clean list"; fi
    case $rc in
        2) ;;
        0)
            warn "these packages have updates pending:"
            head -n 10 -- "$out" | sed 's/^/     /' >&2
            rm -rf -- "$db" "$out" "$err"
            die "installing packages now would make a partial upgrade; $upgrade. Nothing was changed" ;;
        *)
            warn "$(head -c 300 -- "$err")"
            rm -rf -- "$db" "$out" "$err"
            die "couldn't check for pending updates (checkupdates exit $rc$said), so packages aren't installed: check your network and mirrors, $upgrade. Nothing was changed" ;;
    esac
    if ! compgen -G "$db/sync/*.db" >/dev/null; then
        rm -rf -- "$db" "$out" "$err"
        die "the pending-update check gave no package databases to compare with; nothing was changed"
    fi
    mine=$(pacman -Sp --print-format '%r/%n %v' -- "${MISSING_PKGS[@]}" 2>/dev/null | LC_ALL=C sort) &&
        fresh=$(pacman --dbpath "$db" -Sp --print-format '%r/%n %v' -- "${MISSING_PKGS[@]}" 2>/dev/null | LC_ALL=C sort) ||
        { rm -rf -- "$db" "$out" "$err"; die "pacman couldn't resolve the packages to install; nothing was changed"; }
    rm -rf -- "$db" "$out" "$err"
    if [[ -z $mine || $mine != "$fresh" ]]; then
        warn "your local package databases are out of date: pacman would install other versions than the mirrors have"
        die "$upgrade. Nothing was changed"
    fi
}

run_step() {
    local id=$1 what=$2 arg=$3 before after backup=- rc=0
    case $what in
        packages)
            local pkgs=("${MISSING_PKGS[@]}")
            jrnl intent "$id" run - packages - -
            info "Installing packages (pacman asks before it changes anything)"
            sudo pacman -S --needed "${pkgs[@]}" || rc=$?
            jrnl done "$id" "$( ((rc)) && echo "failed:$rc" || echo ok)"
            ((rc == 0)) || die "pacman didn't install the packages (exit $rc); nothing else was changed" ;;
        fonts)
            jrnl intent "$id" run - fonts - -
            seam "$id" intent
            fetch_fonts || rc=$?
            seam "$id" fetched
            if ((rc)); then
                FONTS_FAILED=1
                rm -rf -- "$RUN/fonts"
                warn "so no fonts are installed; going on with the rest"
            fi
            jrnl done "$id" "$( ((rc)) && echo "failed:$rc" || echo ok)" ;;
        fccache)
            rmdir -- "$RUN/fonts" 2>/dev/null || true
            jrnl intent "$id" run - fccache - -
            fc-cache -f -- "$arg" >/dev/null 2>&1 || warn "fc-cache failed; new fonts show up after your next login"
            jrnl done "$id" ok ;;
        ipc)
            safe_here "$arg"
            [[ -L $arg || ( -e $arg && ! -f $arg ) ]] && die "$(tilde "$arg") changed while installing; stopped"
            before=$(state_of "$arg")
            if [[ $before != missing ]]; then
                backup=files/$id
                cp -p -- "$arg" "$RUN/$backup" && [[ $(state_of "$RUN/$backup") == "$before" ]] ||
                    die "couldn't back up $(tilde "$arg"); stopped before changing it"
            fi
            jrnl intent "$id" generate "$arg" "$before" '?' "$backup"
            info "Collecting IPC commands for the notes drawer"
            # The generator writes next to itself: run the installed copy's,
            # so it writes the file journaled above.
            python3 "${arg%/*}/scripts/gen-ipc-commands.py" || rc=$?
            after=$(state_of "$arg")
            jrnl done "$id" "$( ((rc)) && echo "failed:$rc" || echo ok)" "$after"
            ((rc == 0)) || warn "couldn't generate the IPC list; run $SRC_DIR/scripts/gen-ipc-commands.py later" ;;
        venv)
            local entry pkgs=
            for entry in "${VENVS[@]}"; do [[ ${entry%%:*} == "$arg" ]] && pkgs=${entry#*:}; done
            safe_here "$arg"
            [[ -e $arg || -L $arg ]] && die "$(tilde "$arg") appeared while installing; stopped"
            jrnl intent "$id" venv "$arg" missing '?' -
            info "Setting up venv $(tilde "$arg") ($pkgs)"
            # shellcheck disable=SC2086
            { python3 -m venv -- "$arg" && "$arg/bin/pip" install --quiet $pkgs; } || rc=$?
            after=$(state_of "$arg")
            jrnl done "$id" "$( ((rc)) && echo "failed:$rc" || echo ok)" "$after"
            ((rc == 0)) || die "couldn't set up the venv $(tilde "$arg"); stopped" ;;
    esac
}

do_step() {
    local id=$1 rec=$2 type path a b desc after tmp
    IFS=$US read -r type path a b desc <<<"$rec"
    info "$desc"
    # The plan was made before you agreed: its folders are checked again now.
    [[ $path == - ]] || safe_here "$path"
    case $type in
        dir)
            [[ -e $path || -L $path ]] && die "$(tilde "$path") appeared while installing; stopped"
            jrnl intent "$id" dir "$path" missing dir -
            seam "$id" intent
            mkdir -- "$path" || die "couldn't create $(tilde "$path"); stopped"
            jrnl done "$id" ok ;;
        link)
            [[ -e $path || -L $path ]] && die "$(tilde "$path") appeared while installing; stopped"
            after="link:$(printf '%s' "$a" | hex)"
            jrnl intent "$id" link "$path" missing "$after" -
            seam "$id" intent
            ln -sT -- "$a" "$path" || die "couldn't create $(tilde "$path"); stopped"
            [[ $(state_of "$path") == "$after" ]] || die "$(tilde "$path") isn't as made; stopped"
            jrnl done "$id" ok ;;
        move)
            local before
            [[ -e $path || -L $path ]] || die "$(tilde "$path") went away while installing; stopped"
            [[ $(stat -c %d -- "${path%/*}") == $(stat -c %d -- "$RUN") ]] ||
                die "$(tilde "$path") is on another filesystem than $(tilde "$BACKUPS"), so it can't be moved aside in one step; move it aside yourself, then run this again"
            before=$(state_of "$path")
            jrnl intent "$id" move "$path" "$before" missing "moved/$id"
            seam "$id" intent
            safe_here "$path"
            [[ $(state_of "$path") == "$before" ]] || die "$(tilde "$path") changed while installing; stopped"
            mv -T -- "$path" "$RUN/moved/$id" || die "couldn't move $(tilde "$path") aside; stopped"
            seam "$id" placed
            [[ ! -e $path && ! -L $path && $(state_of "$RUN/moved/$id") == "$before" ]] ||
                die "moving $(tilde "$path") aside didn't go as it should; stopped"
            jrnl done "$id" ok ;;
        tree)
            [[ -e $path || -L $path ]] && die "$(tilde "$path") appeared while installing; stopped"
            after=$(state_of "$a")
            jrnl intent "$id" tree "$path" missing "$after" -
            seam "$id" intent
            new_temp "$path" "$id" -d
            tmp=$TMP
            { [[ -d $tmp && ! -L $tmp ]] && cp -a -- "$a/." "$tmp/" && chmod "$(stat -c %a -- "$a")" -- "$tmp" &&
                [[ $(state_of "$tmp") == "$after" ]]; } ||
                { rm -rf -- "$tmp"; die "couldn't copy $(tilde "$a"); stopped"; }
            jrnl temp "$id" "$tmp" "$after"
            [[ -e $path || -L $path ]] && { rm -rf -- "$tmp"; die "$(tilde "$path") appeared while installing; stopped"; }
            safe_here "$path"
            mv -Tn -- "$tmp" "$path" 2>/dev/null
            [[ ! -e $tmp ]] || { rm -rf -- "$tmp"; die "$(tilde "$path") appeared while installing; stopped"; }
            seam "$id" placed
            # What the shell's settings in the copy were, for a restore to tell
            # which have changed (it only trusts this if the folder's checksum
            # in the journal agrees).
            if [[ $path == "$TARGET" ]]; then copied_states "$path" >"$RUN/copied.tsv" || warn "couldn't write $(tilde "$RUN/copied.tsv")"; fi
            jrnl done "$id" ok ;;
        remove)
            local before backup=files/$id
            [[ -f $path && ! -L $path ]] || die "$(tilde "$path") changed while installing; stopped"
            before=$(state_of "$path")
            cp -p -- "$path" "$RUN/$backup" && [[ $(state_of "$RUN/$backup") == "$before" ]] ||
                die "couldn't back up $(tilde "$path"); stopped before changing it"
            jrnl intent "$id" remove "$path" "$before" missing "$backup"
            seam "$id" intent
            rm -f -- "$path" || die "couldn't remove $(tilde "$path"); stopped"
            jrnl done "$id" ok ;;
        run) run_step "$id" "$a" "$b" ;;
        *) content_step "$id" "$type" "$path" "$a" "$b" ;;
    esac
}

on_exit() {
    local rc=$?
    if [[ -n $RUN && -f $JOURNAL ]] && ! grep -qx complete "$JOURNAL"; then
        warn "Stopped part-way. What was done is in $(tilde "$RUN"); to undo it:"
        warn "  $SRC_DIR/install.sh --restore $RUN"
    fi
    return "$rc"
}
trap on_exit EXIT

# A step only the fonts need: putting one in place, making their folders, or
# refreshing their cache.
font_step() {
    local type path a b desc
    IFS=$US read -r type path a b desc <<<"$1"
    [[ $type == fetch || ( $type == run && $a == fccache ) || ( $type == dir && ( $path == "$FONT_DIR" || $path == "${FONT_DIR%/*}" ) ) ]]
}

# Make the plan: the packages first (after their check), then the rest.
execute_plan() {
    local i rec
    ((${#ACT[@]})) || { info "Nothing to change"; return 0; }
    for i in "${!ACT[@]}"; do
        rec=${ACT[i]}
        ((FONTS_FAILED)) && font_step "$rec" && continue
        if [[ $rec == run"$US"*"$US"packages"$US"* ]]; then package_check; fi
        start_run
        do_step $((i + 1)) "$rec"
    done
    jrnl complete
    ((FONTS_FAILED)) || info "Done. This run's backup and journal: $(tilde "$RUN")"
    ((FONTS_FAILED)) && info "Done, but for the fonts. This run's backup and journal: $(tilde "$RUN")"
    info "To undo it: $SRC_DIR/install.sh --restore $RUN"
}

# ── Checking the starters ────────────────────────────────────────────────────
# A starter is checked by its compositor after it's installed. The run that
# installed it lists it in its folder ("unchecked") until it has passed, so a
# later run checks it again instead of taking it for a config of yours:
# a check that failed, or couldn't be made, is never forgotten.

# unchecked_runs NAME: the runs (not restored) whose starter hasn't passed.
unchecked_runs() {
    local d
    [[ -d $BACKUPS && ! -L $BACKUPS ]] || return 0
    for d in "$BACKUPS"/*/; do
        d=${d%/}
        [[ -f $d/unchecked && ! -L $d/unchecked && ! -e $d/restored ]] || continue
        grep -qx "$1" "$d/unchecked" && printf '%s\n' "$d"
    done
    return 0
}
# starter_ok NAME RUNS: it has passed, or isn't there any more.
starter_ok() {
    local d
    while IFS= read -r d; do
        sed -i "/^$1\$/d" "$d/unchecked" || warn "couldn't write to $(tilde "$d"): the $1 starter will be checked again next time"
    done <<<"$2"
}
verify_hyprland() {
    # Hyprland only checks a config with a runtime folder: a private one, so
    # it works without a login session, and leaves a running one alone.
    local rt out rc=0
    rt=$(mktemp -d) || return 1
    out=$(XDG_RUNTIME_DIR=$rt Hyprland --verify-config -c "$1" 2>&1) || rc=$?
    rm -rf -- "$rt"
    printf '%s\n' "$out"
    ((rc == 0)) && grep -q '^config ok' <<<"$out"
}
verify_niri() { niri validate -c "$1" 2>&1; }
# check_starter NAME PROGRAM CONFIG COMMAND
check_starter() {
    local name=$1 prog=$2 conf=$3 cmd=$4 runs run out
    runs=$(unchecked_runs "$name")
    [[ -n $runs ]] || return 0
    [[ -e $conf || -L $conf ]] || { starter_ok "$name" "$runs"; return 0; }
    if ! command -v "$prog" >/dev/null; then UNCHECKED+=("$prog"); return 0; fi
    if out=$("verify_$name" "$conf"); then
        starter_ok "$name" "$runs"
        info "$prog accepts $(tilde "$conf")"
        return 0
    fi
    run=${runs##*$'\n'} # the newest
    CONFIG_BAD=$run
    warn "$prog doesn't accept $(tilde "$conf"), which the installer made:"
    { grep -v '^[[:space:]]*$' <<<"$out" || true; } | tail -n 12 | sed 's/^/     /' >&2
    warn "check it again with: $cmd $conf"
    warn "To undo the run that installed it: $SRC_DIR/install.sh --restore $run"
}
# Also those of earlier runs, whichever compositor this one is for. (A config
# that was yours isn't checked: nothing in it was changed.)
check_starters() {
    check_starter hyprland Hyprland "$CONFIG_HOME/hypr/hyprland.lua" "Hyprland --verify-config -c"
    check_starter niri niri "$CONFIG_HOME/niri/config.kdl" "niri validate -c"
}
post_checks() {
    seam check start
    check_starters
    check_scale
}
check_scale() {
    command -v jq >/dev/null || return 0
    local scaled
    if [[ -n ${NIRI_SOCKET-} ]]; then
        scaled=$(niri msg -j outputs 2>/dev/null | jq -r '.[] | select(.logical and .logical.scale != 1) | "\(.name) (\(.logical.scale)x)"') || return 0
        [[ -z $scaled ]] && return 0
        warn "monitor scale is not 1 on: $scaled"
        warn "panels are sized for scale 1 and will look larger; set \`scale 1\` in that output's section"
        warn "of $CONFIG_HOME/niri/config.kdl"
        return 0
    fi
    command -v hyprctl >/dev/null || return 0
    scaled=$(hyprctl monitors -j 2>/dev/null | jq -r '.[] | select(.scale != 1) | "\(.name) (\(.scale)x)"' 2>/dev/null) || return 0
    [[ -z $scaled ]] && return 0
    warn "monitor scale is not 1 on: $scaled"
    warn "panels are sized for scale 1 and will look larger; set it in your Hyprland monitor rule, e.g."
    warn "  monitor = , preferred, auto, 1"
}

# ── What the shell writes ────────────────────────────────────────────────────

# The files the shell keeps its settings and state in, in its own folder: what
# changes there by using it. Those that .gitignore lists, and panorama.json
# (which is in git too); the tests check that this list has them all.
SHELL_STATE=(
    barlayout.conf barsettings.json calendar_notes.conf cavawidget.json clipboardhistory.json
    colors/Colors.json config/workspacedisc.json desktoptheme.json desktopwidgets.json dns.json
    edgecommands.json edgeline.json features.json homeoutput.json ipc-commands.json launcher.json
    lockscreen.json lyrics.json nightlight.json notepad.conf notes.conf notifications.json
    opening.json palette.json panorama.json pet.json screenrecord.json weather.json windowlook.json
)

# instance_config PID: the QML file a running Quickshell was started with, from
# the lock file it keeps for as long as it runs: strings, each its length in
# bytes (4 bytes), then UTF-16, the second being that path. Fails if it can't
# be read, or isn't plain ASCII.
instance_config() {
    local f=${XDG_RUNTIME_DIR:-/run/user/$EUID}/quickshell/by-pid/$1/instance.lock x n i c out=
    [[ -f $f && -r $f ]] || return 1
    x=$(head -c 16384 -- "$f" 2>/dev/null | hex)
    for i in 1 2; do
        [[ ${x:0:8} =~ ^0000[0-9a-f]{4}$ ]] || return 1
        n=$((16#${x:0:8} * 2))
        ((n > 0 && n % 4 == 0 && ${#x} >= 8 + n)) || return 1
        ((i == 1)) && x=${x:8 + n}
    done
    x=${x:8:n}
    for ((i = 0; i < n; i += 4)); do
        [[ ${x:i:4} =~ ^00[2-7][0-9a-f]$ ]] || return 1
        printf -v c '%b' "\\x${x:i + 2:2}"
        out+=$c
    done
    [[ $out == /* ]] || return 1
    printf '%s' "$out"
}

# copied_states DIR: the settings and notes of the shell's that are in DIR, and
# the state of each.
copied_states() {
    local rel
    for rel in "${SHELL_STATE[@]}"; do
        [[ -f $1/$rel && ! -L $1/$rel ]] || continue
        printf '%s\t%s\n' "$rel" "$(state_of "$1/$rel")"
    done
}

# matugen_writes PID CONFIG: whether matugen, run as process PID with that
# config (none given: its own), writes anything of this shell's: the config
# names a file in the shell's folders, niri's colours, or a file in $WATCH.
# Earlier versions had their templates in matugen's own config, next to yours.
# A config that can't be read counts, to be safe; with none, it writes nothing.
matugen_writes() {
    local pid=$1 conf=$2 e home=$HOME xdg= text w cwd
    local -a env=()
    { mapfile -d '' -t env <"/proc/$pid/environ"; } 2>/dev/null || return 0
    for e in "${env[@]}"; do case $e in HOME=*) home=${e#*=} ;; XDG_CONFIG_HOME=/*) xdg=${e#*=} ;; esac; done
    xdg=${xdg:-$home/.config}
    if [[ -z $conf ]]; then
        conf=$xdg/matugen/config.toml
        [[ -e $conf || -L $conf ]] || return 1
    elif [[ $conf != /* ]]; then
        cwd=$(readlink -- "/proc/$pid/cwd") || return 0
        conf=$cwd/$conf
    fi
    [[ $(realpath -m -- "$conf") != "$(realpath -m -- "$CONFIG_HOME/nirvana-shell/matugen.toml")" ]] || return 0
    [[ -f $conf && -r $conf ]] || return 0
    # Without its comments, and with the home folder written out.
    text=$(grep -vE '^[[:space:]]*#' -- "$conf" | tr -d '\0') || true
    text=${text//\$\{HOME\}/"$home"}
    text=${text//\$HOME/"$home"}
    text=${text//\$\{XDG_CONFIG_HOME\}/"$xdg"}
    text=${text//\$XDG_CONFIG_HOME/"$xdg"}
    text=${text//\~\//"$home/"}
    [[ $text != *colors/Colors.json* && $text != *niri-colors.kdl* ]] || return 0
    for w in "$TARGET/" "$SRC_DIR/" "$CONFIG_HOME/nirvana-shell/" "$CONFIG_HOME/niri/colors.kdl" "${WATCH[@]}"; do
        [[ $text != *"$w"* ]] || return 0
    done
    return 1
}

# shell_running [CHECKOUT]: what's running of yours that writes the files a
# restore changes, a line each: Quickshell with a config in this shell's
# folder (the lock screen is one of its own), and matugen making the shell's
# colours, by any version of its scripts. A Quickshell with another config
# isn't listed, nor matugen with one that has nothing of the shell's; one
# that can't be told is, to be safe. Only looks: nothing is ever stopped from
# here. And it only sees what runs at that moment: it's no lock.
WATCH=()
shell_running() {
    local p pid comm conf real root a ours i makes
    local -a args roots=()
    for root in "$TARGET" "$SRC_DIR" "${1:-$SRC_DIR}"; do
        roots+=("$root" "$(realpath -m -- "$root")")
    done
    [[ -r /proc/self/comm ]] || { echo "can't tell whether the shell is running (/proc isn't there)"; return; }
    for p in /proc/[0-9]*; do
        [[ -O $p ]] || continue
        { read -r comm <"$p/comm"; } 2>/dev/null || continue
        case $comm in qs | quickshell | .qs-wrapped* | .quickshell-wra* | matugen | .matugen-wrap* | bash | sh | dash | nice | wallpaper-apply | matugen-shell) ;; *) continue ;; esac
        args=()
        { mapfile -d '' -t args <"$p/cmdline"; } 2>/dev/null || continue
        ((${#args[@]})) || continue
        pid=${p#/proc/}
        case $comm in
            qs | quickshell | .qs* | .quickshell*) ;;
            *)
                # The shell's scripts; matugen itself, or about to be (nice);
                # or a command of the shell's that runs it (sh -c).
                makes= conf=
                for ((i = 0; i < ${#args[@]}; i++)); do
                    a=${args[i]}
                    case $a in
                        --dry-run) makes=; break ;; # (writes nothing)
                        */wallpaper-apply | wallpaper-apply | */matugen-shell | matugen-shell) makes=shell ;;
                        */matugen | matugen) makes=${makes:-matugen} ;;
                        *matugen\ image\ * | *matugen\ color\ * | *matugen\ json\ *)
                            [[ $a == *--dry-run* ]] || makes=${makes:-matugen} ;;
                        -c | --config) [[ $makes != matugen ]] || conf=${args[i + 1]-} ;;
                        --config=*) [[ $makes != matugen ]] || conf=${a#*=} ;;
                        -c?*) [[ $makes != matugen ]] || { conf=${a#-c}; conf=${conf#=}; } ;;
                    esac
                done
                if [[ $makes == shell ]] || { [[ $makes == matugen ]] && matugen_writes "$pid" "$conf"; }; then
                    echo "a wallpaper's colours are being made (process $pid): wait until that's done"
                fi
                continue ;;
        esac
        if conf=$(instance_config "$pid"); then
            real=$(realpath -m -- "$conf")
            ours=0
            for root in "${roots[@]}"; do [[ $conf == "$root"/* || $real == "$root"/* ]] && ours=1; done
            ((ours)) && echo "the shell is running (process $pid, $(tilde "$conf")): quit it with: qs kill --pid $pid"
            continue
        fi
        # Not a shell but a command sent to one, or about them.
        for a in "${args[@]}"; do
            case $a in ipc | msg | list | log | kill) continue 2 ;; esac
        done
        echo "Quickshell is running (process $pid), and its config can't be told: if it's this shell, quit it with: kill $pid"
    done
    return 0
}

# ── Moving into the backup folder ────────────────────────────────────────────
# A restore moves the shell's settings there, and what it removes on its way
# out, with a single rename: never a copy followed by a delete, which is what
# mv does by itself between file systems.

# mount_of PATH: the mount PATH is in. The same device number isn't enough for
# a rename: one file system can be mounted twice (a bind mount).
mount_of() {
    local p m best=
    p=$(realpath -e -- "$1" 2>/dev/null) && [[ -r /proc/self/mountinfo ]] || return 0
    while read -r _ _ _ _ m _; do
        [[ $m == *\\* ]] && printf -v m '%b' "${m//\\/\\0}"
        [[ $p == "$m" || $p == "${m%/}"/* ]] && ((${#m} >= ${#best})) && best=$m
    done </proc/self/mountinfo
    printf '%s' "$best"
}
# same_mount A B: whether a rename from one to the other can work.
same_mount() {
    ! test_fail device archive && [[ $(stat -c %d -- "$1") == "$(stat -c %d -- "$2")" && $(mount_of "$1") == "$(mount_of "$2")" ]]
}
# dest_bad DIR REL: why DIR/REL, in the backup folder DIR, can't be moved to
# safely, or nothing: every folder on the way that's there must be a folder
# (not a symlink to one), yours, only yours to write to, and in the same mount.
dest_bad() {
    local d=$1 rest=$2 m
    while :; do
        if [[ -L $d ]]; then printf '%s is a symlink' "$(tilde "$d")"; return; fi
        [[ -e $d ]] || return 0
        [[ -d $d ]] || { printf "%s isn't a folder" "$(tilde "$d")"; return; }
        [[ $(stat -c %u -- "$d") == "$EUID" ]] || { printf "%s isn't yours" "$(tilde "$d")"; return; }
        m=$(stat -c %a -- "$d")
        (((8#$m & 8#022) == 0)) || { printf 'others can write to %s' "$(tilde "$d")"; return; }
        [[ -w $d && -x $d ]] || { printf "%s can't be written to" "$(tilde "$d")"; return; }
        [[ $d == "$1" ]] || same_mount "$d" "$1" || { printf '%s is on another filesystem than the rest of the backup folder' "$(tilde "$d")"; return; }
        [[ $rest == */* ]] || return 0
        d=$d/${rest%%/*}
        rest=${rest#*/}
    done
}
# rename_only FROM TO: move by renaming, or not at all; never over anything.
# Its caller checks what's where afterwards.
rename_only() { mv --no-copy -Tn -- "$1" "$2" 2>/dev/null || true; }
can_rename_only() { [[ $(mv --help 2>/dev/null) == *--no-copy* ]]; }

# ── Restoring ────────────────────────────────────────────────────────────────

restore_main() {
    local dir j line n=0 header=0 id last=0 source=$SRC_DIR
    local -a ids=()
    declare -A I_TYPE=() I_PATH=() I_BEFORE=() I_AFTER=() I_BACKUP=() I_DONE=()
    [[ -d $BACKUPS && ! -L $BACKUPS ]] || die "there are no backups in $(tilde "$BACKUPS")"
    dir=$(realpath -e -- "$RESTORE_DIR" 2>/dev/null) || die "no such backup folder: $RESTORE_DIR"
    [[ $dir == "$(realpath -e -- "$BACKUPS")"/* && ${dir#"$(realpath -e -- "$BACKUPS")"/} != */* ]] ||
        die "$RESTORE_DIR isn't one of the installer's backup folders (they're in $(tilde "$BACKUPS"))"
    [[ ! -L ${RESTORE_DIR%/} ]] || die "$RESTORE_DIR is a symlink; give the backup folder itself"
    [[ $(stat -c %u -- "$dir") == "$EUID" && $(stat -c %a -- "$dir") == 700 ]] ||
        die "$(tilde "$dir") isn't private to you; not restoring from it"
    j=$dir/journal.tsv
    [[ -f $j && ! -L $j ]] || die "$(tilde "$dir") has no journal; not restoring from it"
    RUN_ID=${dir##*/}

    # take_temp LINE WHY temp ID PATH STATE [restore-]: a temporary file the
    # run (or an earlier restore) made for step ID, next to that step's path
    # and named for it, in the state given: one restore may remove.
    declare -A TEMP_OK=()
    take_temp() {
        local ln=$1 why=$2 tid=$4 tp=$5 ts=$6 kind=${7-} want
        (($# == 6 || $# == 7)) || die "$why $ln"
        [[ -n ${I_TYPE[$tid]-} && ${I_PATH[$tid]} != - ]] || die "$why $ln (a temporary file of no step)"
        want="${I_PATH[$tid]%/*}/.${I_PATH[$tid]##*/}.nirvana-$kind"
        normal_path "$tp" && [[ $tp == "$want"* && ${tp#"$want"} =~ ^[A-Za-z0-9]{8}$ ]] || die "$why $ln (a temporary file's name)"
        [[ $ts =~ $DESC ]] || die "$why $ln (states)"
        TEMP_OK[$tp]+=" $ts"
    }
    local bad="the journal $(tilde "$j") is damaged at line"
    local DESC='^(missing|other|dir|file:[0-7]{3,4}:[0-9a-f]{64}|link:([0-9a-f]{2})*|dir:[0-7]{3,4}:[0-9a-f]{64})$'
    local -a f
    while IFS= read -r line || [[ -n $line ]]; do
        n=$((n + 1))
        IFS=$'\t' read -r -a f <<<"$line"
        if ((n == 1)); then
            [[ $line == $'#nirvana-shell-journal\t1' ]] || die "$(tilde "$j") isn't a journal this installer can read"
            continue
        fi
        case ${f[0]-} in
            '#home') [[ ${f[1]-} == "$HOME" && ${#f[@]} == 2 ]] || die "$bad $n: it's for another home folder" ;;
            '#source') normal_path "${f[1]-}" && [[ ${f[1]} == "$HOME"/* && ${#f[@]} == 2 ]] || die "$bad $n (a checkout outside your home)"
                source=${f[1]} ;;
            '#created' | '#installer' | '#options') ;;
            intent)
                ((${#f[@]} == 7)) || die "$bad $n"
                id=${f[1]}
                [[ $id =~ ^[1-9][0-9]*$ ]] && ((id > last)) || die "$bad $n (step numbers)"
                last=$id
                case ${f[2]} in dir | link | copy | text | fetch | append | replace | replace_text | move | tree | remove | run | generate | venv) ;; *) die "$bad $n (step kind)" ;; esac
                if [[ ${f[2]} == run ]]; then
                    [[ ${f[3]} == - ]] || die "$bad $n"
                else
                    normal_path "${f[3]}" && [[ ${f[3]} == "$HOME"/* ]] || die "$bad $n (a path outside your home: ${f[3]})"
                    [[ ${f[4]} =~ $DESC && ( ${f[5]} =~ $DESC || ${f[5]} == '?' ) ]] || die "$bad $n (states)"
                fi
                [[ ${f[6]} == - || ${f[6]} == "files/$id" || ${f[6]} == "moved/$id" ]] || die "$bad $n (backup)"
                ids+=("$id")
                I_TYPE[$id]=${f[2]} I_PATH[$id]=${f[3]} I_BEFORE[$id]=${f[4]} I_AFTER[$id]=${f[5]} I_BACKUP[$id]=${f[6]} ;;
            done)
                ((${#f[@]} == 3 || ${#f[@]} == 4)) || die "$bad $n"
                id=${f[1]}
                [[ -n ${I_TYPE[$id]-} && -z ${I_DONE[$id]-} ]] || die "$bad $n (a step finished twice, or never started)"
                [[ ${f[2]} == ok || ${f[2]} =~ ^failed:[0-9]+$ ]] || die "$bad $n"
                I_DONE[$id]=${f[2]}
                if ((${#f[@]} == 4)); then
                    [[ ${f[3]} =~ $DESC ]] || die "$bad $n (states)"
                    I_AFTER[$id]=${f[3]}
                fi ;;
            temp) take_temp "$n" "$bad" "${f[@]}" ;;
            complete) ((${#f[@]} == 1)) || die "$bad $n" ;;
            *) die "$bad $n" ;;
        esac
    done <"$j"
    ((n > 0)) || die "$(tilde "$j") is empty"
    # The restore's own temporary files, from an earlier restore of this run
    # (none, if that was stopped before it recorded any).
    local rj=$dir/restore.tsv
    if [[ -e $rj || -L $rj ]]; then
        [[ -f $rj && ! -L $rj ]] || die "$(tilde "$rj") isn't a plain file; not restoring from $(tilde "$dir")"
        local rn=0
        while IFS= read -r line || [[ -n $line ]]; do
            rn=$((rn + 1))
            IFS=$'\t' read -r -a f <<<"$line"
            [[ ${f[0]-} == temp ]] || die "$(tilde "$rj") is damaged at line $rn"
            take_temp "$rn" "$(tilde "$rj") is damaged at line" "${f[@]}" restore-
        done <"$rj"
    fi

    # The backups must be as they were when made.
    local b
    for id in "${ids[@]}"; do
        b=${I_BACKUP[$id]}
        [[ $b == - ]] && continue
        if [[ -e $dir/$b || -L $dir/$b ]]; then
            [[ $(state_of "$dir/$b") == "${I_BEFORE[$id]}" ]] ||
                die "the backup $(tilde "$dir/$b") has changed since it was made; not restoring from $(tilde "$dir")"
        elif [[ $b == files/* ]]; then
            die "the backup $(tilde "$dir/$b") is missing; not restoring from $(tilde "$dir")"
        fi
    done

    # Each path's state before the run first touched it: what a whole restore
    # puts back. A step whose path is back to it is undone already.
    declare -A FIRST=()
    for id in "${ids[@]}"; do
        [[ ${I_TYPE[$id]} == run || -n ${FIRST[${I_PATH[$id]}]-} ]] || FIRST[${I_PATH[$id]}]=$id
    done
    undone() { local fid=${FIRST[$path]}; [[ $fid != "$id" && $cur == "${I_BEFORE[$fid]}" ]]; }

    # What this run made, that using the shell changes. A step whose file isn't
    # as it was made any more is a conflict, but for these: they're the
    # shell's to write, so they're moved into the backup folder (archive/, by
    # their paths from your home) instead of being removed.
    #
    # shell_state PATH: whether it's on the list, in the shell's folder.
    shell_state() {
        local rel
        case $1 in
            "$TARGET"/*) rel=${1#"$TARGET"/} ;;
            "$source"/*) rel=${1#"$source"/} ;;
            *) return 1 ;;
        esac
        [[ " ${SHELL_STATE[*]} " == *" $rel "* ]]
    }
    # runtime_step: whether step $id made one: the run finished creating it
    # (nothing was there before).
    runtime_step() {
        [[ $before == missing && ${I_DONE[$id]-} == ok && ${FIRST[$path]} == "$id" && -z ${PUT[$path]-} ]] || return 1
        [[ $type == text && $path == "$DATA_DIR/github.json" ]] && return 0
        case $type:${path##*/} in
            generate:ipc-commands.json) shell_state "$path" ;;
            copy:ipc-commands.json | copy:panorama.json) return 1 ;;
            copy:*) shell_state "$path" ;;
            *) return 1 ;;
        esac
    }
    # archive_step PATH STATE: plan moving it there; or a conflict, if that
    # can't be done safely in one step.
    declare -A PLANNED=()
    archive_step() {
        local p=$1 st=$2 to i=1 why
        if ! can_rename_only; then
            conflicts+=("$(tilde "$p") can't be moved to the backup folder safely: this system's mv has no --no-copy (update coreutils)")
            return
        fi
        [[ $(stat -c %u -- "$p") == "$EUID" ]] || { conflicts+=("$(tilde "$p") isn't yours any more"); return; }
        to=archive/${p#"$HOME"/}
        why=$(dest_bad "$dir" "$to")
        [[ -z $why ]] || { conflicts+=("$why, so $(tilde "$p") can't be kept there safely"); return; }
        if ! same_mount "$p" "$dir"; then
            conflicts+=("$(tilde "$p") is on another filesystem (or mount) than the backup folder, so it can't be moved there in one step: move it elsewhere yourself")
            return
        fi
        while [[ -e $dir/$to || -L $dir/$to || -n ${PLANNED[$to]-} ]]; do i=$((i + 1)); to=archive/${p#"$HOME"/}.$i; done
        PLANNED[$to]=1
        steps+=("archive$US$id$US$p$US$st$US$to")
        GONE[$p]=1
    }
    # niri's colours: matugen writes them later, so no step has them. They're
    # the installer's if this run created the folder they're in, this run or
    # one since created matugen's template for them, and they still say that
    # matugen made them.
    archive_niri_colours() {
        local p=$1 d made=0
        for d in "$dir" "${since[@]}"; do
            TPL=$2 awk -F'\t' '$1 == "intent" && $3 == "copy" && $4 == ENVIRON["TPL"] && $5 == "missing" { id = $2 }
                $1 == "done" && id != "" && $2 == id && $3 == "ok" { f = 1 } END { exit !f }' "$d/journal.tsv" && made=1
        done
        ((made)) && [[ ${I_DONE[$id]-} == ok && -f $p && ! -L $p ]] || return 0
        [[ $(head -n 1 -- "$p" | tr -d '\0') == "// This file is autogenerated by matugen."* ]] || return 0
        archive_step "$p" "$(state_of "$p")"
    }
    # The shell's folder, when the run copied it (--copy): it goes as a whole,
    # so all the shell's settings and notes in it are archived first, changed
    # or not. The journal has only one checksum for the folder, so to tell
    # whether anything else in it has changed, those files are put back on
    # paper as they were when it was copied. What each was then (its state, or
    # missing) is in the run's copied.tsv; for runs from before there was one,
    # it's worked out, from the files there now, those in the checkout, and
    # when they were last changed. A guess counts only if the checksum agrees,
    # so none can hide a change of yours. Then $cur is $after, and $tree_want
    # is set: the folder isn't removed without that. Fails if none agrees.
    archive_in_tree() {
        local rel p g t0 how c st set tried=
        local -a caches=() found=() new=() pyc=() late_pyc=() skip0=("${TREE_SKIP[@]}") hows=()
        declare -A as0=() now=() src=() late=() rec=() was=()
        for g in "${!TREE_AS[@]}"; do as0[$g]=${TREE_AS[$g]}; done
        t0=$(stat -c %.9Y -- "$j")
        for rel in "${SHELL_STATE[@]}"; do
            p=$path/$rel
            [[ -z ${GONE[$p]-} && -z ${PUT[$p]-} && -z $(parents_bad "$p") ]] || continue
            [[ -f $source/$rel && ! -L $source/$rel ]] && src[$rel]=$(state_of "$source/$rel")
            if [[ -f $p && ! -L $p ]]; then
                now[$rel]=$(state_of "$p")
                found+=("$rel")
                c=$(stat -c %.9Z -- "$p")
                ((10#${c//[!0-9]/} <= 10#${t0//[!0-9]/})) || late[$rel]=1
            elif [[ -e $p || -L $p ]]; then continue
            else now[$rel]=missing; fi
        done
        # Python's compiled files, from running the shell's scripts.
        while IFS= read -r -d '' p; do
            rel=${p#"$path"/}
            [[ -z $(find "$p" -mindepth 1 ! \( -type f -name '*.pyc' \) -print -quit) ]] || continue
            pyc+=("$rel")
            [[ -z $(find "$p" -cnewer "$j" -print -quit) ]] || late_pyc+=("$rel")
        done < <(find "$path" -type d -name __pycache__ -prune -print0)
        if [[ -f $dir/copied.tsv && ! -L $dir/copied.tsv ]]; then
            while IFS=$'\t' read -r rel st; do
                [[ -n $rel && -n ${now[$rel]-} && $st =~ ^file:[0-7]{3,4}:[0-9a-f]{64}$ ]] && rec[$rel]=$st
            done <"$dir/copied.tsv"
            hows=(recorded)
        fi
        # LATE:GONE, for the files changed since and those not there now: as
        # in the checkout, or not in the copy at all; then all of them alike.
        hows+=(checkout:missing missing:missing checkout:checkout missing:checkout now checkout missing)
        # The compiled files made since are archived; those that were copied
        # with the rest go with it. (The checkout can't tell which: it may
        # have lost its own since, or made some.) So: those changed since,
        # then none, then all.
        caches=(late none all)
        # Exactly as it was copied: nothing to work out.
        if [[ $cur == "$after" ]]; then hows=(now) caches=(none); fi
        for set in "${caches[@]}"; do
            case $set in late) new=("${late_pyc[@]}") ;; none) new=() ;; all) new=("${pyc[@]}") ;; esac
            [[ $tried != *"|${new[*]}|"* ]] || continue
            tried+="|${new[*]}|"
            for how in "${hows[@]}"; do
                was=()
                for rel in "${!now[@]}"; do
                    case $how in
                        recorded) st=${rec[$rel]-missing} ;;
                        now) st=${now[$rel]} ;;
                        checkout) st=${src[$rel]-missing} ;;
                        missing) st=missing ;;
                        *)
                            st=${now[$rel]}
                            if [[ $st == missing ]]; then c=${how#*:}; elif [[ -n ${late[$rel]-} ]]; then c=${how%:*}; else c=; fi
                            [[ $c == checkout ]] && st=${src[$rel]-missing}
                            [[ $c == missing ]] && st=missing ;;
                    esac
                    was[$rel]=$st
                done
                TREE_SKIP=("${skip0[@]}" "${new[@]}") TREE_ADD=() TREE_AS=()
                for g in "${!as0[@]}"; do TREE_AS[$g]=${as0[$g]}; done
                for rel in "${!was[@]}"; do
                    [[ ${was[$rel]} != "${now[$rel]}" ]] || continue
                    if [[ ${was[$rel]} == missing ]]; then TREE_SKIP+=("$rel")
                    else
                        TREE_AS[$rel]=${was[$rel]}
                        [[ ${now[$rel]} != missing ]] || TREE_ADD+=("$rel")
                    fi
                done
                [[ $(state_of "$path") == "$after" ]] || continue
                # Worked out: written down before the first change, so that a
                # restore that's stopped can go on.
                if [[ $how != recorded ]]; then
                    copied=
                    for rel in "${!was[@]}"; do [[ ${was[$rel]} == missing ]] || copied+="$rel"$'\t'"${was[$rel]}"$'\n'; done
                    for g in "${!PUT[@]}"; do [[ $g == "$path"/* ]] && shell_state "$g" && copied+="${g#"$path"/}"$'\t'"${PUT[$g]}"$'\n'; done
                fi
                for rel in "${found[@]}"; do archive_step "$path/$rel" "${now[$rel]}"; done
                for rel in "${new[@]}"; do archive_step "$path/$rel" "$(TREE_SKIP=() TREE_AS=() TREE_ADD=(); state_of "$path/$rel")"; done
                cur=$after
                # What it is once they're moved: what it must be to be removed.
                TREE_SKIP=("${skip0[@]}" "${found[@]}" "${new[@]}") TREE_ADD=() TREE_AS=()
                for g in "${!as0[@]}"; do TREE_AS[$g]=${as0[$g]}; done
                tree_want=$(state_of "$path")
                return 0
            done
        done
        return 1
    }

    # What to do, newest step first; or why not. Each step is WHAT, the
    # step's number, the path and the state it must be in when it's done
    # (and for archive, where to, in the backup folder).
    # Nothing is changed until all of them are known, and then each is
    # checked again (its folders, its state, its backup) right before it's made.
    local -a steps=() conflicts=() notes=()
    declare -A GONE=() LEFT=() PUT=()
    local k g s what want to rel type path before after cur why t tree_want copied= in_copy=
    for id in "${ids[@]}"; do
        case ${I_TYPE[$id]} in
            # (In a copied folder, all the shell's settings are archived.)
            tree) [[ ${I_PATH[$id]} == "$TARGET" ]] && in_copy=$TARGET ;;
            copy | text | append | replace | replace_text | generate) [[ ${I_PATH[$id]} == */matugen/* ]] || WATCH+=("${I_PATH[$id]}") ;;
        esac
    done
    # The runs made since, and those of them not undone yet: they were made on
    # top of this one, so they go first.
    local -a since=()
    local other stamp=${RUN_ID%%-*} newer=
    for other in "$BACKUPS"/*/; do
        other=${other%/}
        g=${other##*/}
        [[ $g =~ ^[0-9]{8}T[0-9]{6}Z- && $RUN_ID =~ ^[0-9]{8}T[0-9]{6}Z- && $g != "$RUN_ID" && ! -L $other && -f $other/journal.tsv ]] || continue
        if [[ ${g%%-*} == "$stamp" ]]; then
            # The same second: by when their first files were written.
            [[ $other/RESTORE.txt -nt $dir/RESTORE.txt ]] || continue
        else
            [[ ${g%%-*} > $stamp ]] || continue
        fi
        since+=("$other")
        [[ -e $other/restored ]] || newer=$other
    done
    # Temporary files left by a stopped run (or restore): only those the
    # journal names, and only as it says they were; anything else is a
    # conflict, left alone.
    for t in "${!TEMP_OK[@]}"; do
        [[ -e $t || -L $t ]] || continue
        why=$(parents_bad "$t")
        if [[ -n $why ]]; then conflicts+=("$why, so the unfinished $(tilde "$t") can't be removed safely"); continue; fi
        if [[ -L $t ]]; then conflicts+=("$(tilde "$t"), an unfinished file of this run's, is a symlink now: left alone"); continue; fi
        cur=$(state_of "$t")
        if [[ " ${TEMP_OK[$t]} " == *" $cur "* ]]; then
            steps+=("leftover$US-$US$t$US$cur")
            LEFT[$t]=1
        else
            conflicts+=("$(tilde "$t"), an unfinished file of this run's, has changed since: left alone")
        fi
    done
    for ((k = ${#ids[@]} - 1; k >= 0; k--)); do
        id=${ids[k]}
        tree_want=
        type=${I_TYPE[$id]} path=${I_PATH[$id]} before=${I_BEFORE[$id]} after=${I_AFTER[$id]} b=${I_BACKUP[$id]}
        if [[ $type == run ]]; then
            notes+=("step $id ran a command (${I_BEFORE[$id]}): not undone")
            continue
        fi
        why=$(parents_bad "$path")
        if [[ -n $why ]]; then
            conflicts+=("$why, so $(tilde "$path") can't be restored safely")
            continue
        fi
        cur=$(state_of "$path")
        [[ -n ${GONE[$path]-} ]] && cur=missing
        # A folder this run copied, then made files in: as it is without the
        # files the restore removes first (worked out by reading only).
        # A folder this run copied, then changed things in: as it will be once
        # the restore has removed what the run made in it, and put back what
        # it changed (worked out by reading only).
        if [[ $type == tree && $cur == dir:* && ( $cur != "$after" || $path == "$TARGET" ) ]]; then
            TREE_SKIP=()
            TREE_AS=()
            for g in "${!GONE[@]}" "${!LEFT[@]}"; do [[ $g == "$path"/* ]] && TREE_SKIP+=("${g#"$path"/}"); done
            for g in "${!PUT[@]}"; do [[ $g == "$path"/* ]] && TREE_AS[${g#"$path"/}]=${PUT[$g]}; done
            cur=$(state_of "$path")
            # The shell's own folder is only ever removed once its settings
            # are accounted for: if they can't be, that's a conflict, even if
            # the folder looks unchanged.
            if [[ $path != "$TARGET" ]]; then tree_want=$after
            elif test_fail copy archive || ! archive_in_tree; then
                tree_want=
                [[ $cur != "$after" ]] || cur=unknown
            fi
            TREE_SKIP=()
            TREE_AS=()
            TREE_ADD=()
        fi
        case $type in
            dir)
                if [[ $cur == missing ]]; then :
                elif [[ $cur == dir:* ]]; then
                    case $path in
                        "$CONFIG_HOME/nirvana-shell") archive_niri_colours "$path/niri-colors.kdl" "$path/templates/niri.kdl" ;;
                        # (Where patch E2's installer had them go.)
                        "$CONFIG_HOME/niri") archive_niri_colours "$path/colors.kdl" "$CONFIG_HOME/matugen/templates/niri.kdl" ;;
                    esac
                    local e left=0
                    while IFS= read -r -d '' e; do
                        [[ -n ${GONE[$e]-} || -n ${LEFT[$e]-} ]] || left=1
                    done < <(find "$path" -mindepth 1 -maxdepth 1 -print0)
                    if ((left)); then notes+=("$(tilde "$path") has files of yours now: kept")
                    else steps+=("rmdir$US$id$US$path${US}dir"); GONE[$path]=1; fi
                else conflicts+=("$(tilde "$path") was a folder this run created; it's something else now"); fi ;;
            link | copy | text | fetch | tree | venv | generate)
                if undone; then :
                elif [[ $type == generate && $before != missing ]]; then
                    if [[ $cur == "$before" ]]; then :
                    elif [[ $after != '?' && $cur == "$after" ]]; then steps+=("putback$US$id$US$path$US$after"); PUT[$path]=$before
                    else conflicts+=("$(tilde "$path") has changed since this run wrote it"); fi
                elif [[ $cur == missing ]]; then :
                elif [[ $after != '?' && $cur == "$after" ]]; then
                    if [[ -n $in_copy && $path == "$in_copy"/* && $cur == file:* ]] && shell_state "$path"; then archive_step "$path" "$cur"
                    else
                        if [[ $type == tree && $path == "$TARGET" ]]; then
                            # None of them may be left in it (but one that's
                            # put back first: its original is in the backup).
                            for rel in "${SHELL_STATE[@]}"; do
                                [[ ! -f $path/$rel || -L $path/$rel || -n ${GONE[$path/$rel]-} || -n ${PUT[$path/$rel]-} || -n $(parents_bad "$path/$rel") ]] ||
                                    conflicts+=("$(tilde "$path/$rel") wouldn't be kept, so $(tilde "$path") isn't removed")
                            done
                        fi
                        [[ $type == tree && -n $tree_want ]] && after=$tree_want
                        steps+=("remove$US$id$US$path$US$after"); GONE[$path]=1
                    fi
                elif [[ $cur == file:* ]] && runtime_step; then archive_step "$path" "$cur"
                else conflicts+=("$(tilde "$path") has changed since this run created it"); fi ;;
            append | replace | replace_text)
                if [[ $cur == "$before" ]] || undone; then :
                elif [[ $cur == "$after" ]]; then steps+=("putback$US$id$US$path$US$after"); PUT[$path]=$before
                else conflicts+=("$(tilde "$path") has changed since this run changed it"); fi ;;
            remove)
                if [[ $cur == "$before" ]] || undone; then :
                elif [[ $cur == missing ]]; then steps+=("putback$US$id$US$path${US}missing")
                else conflicts+=("$(tilde "$path") is there again, and isn't what this run removed"); fi ;;
            move)
                if [[ -e $dir/$b || -L $dir/$b ]]; then
                    if [[ $cur == missing ]]; then steps+=("moveback$US$id$US$path${US}missing")
                    else conflicts+=("$(tilde "$path") is in the way of putting back what this run moved aside"); fi
                elif [[ $cur == "$before" ]]; then :
                else conflicts+=("what this run moved aside from $(tilde "$path") is no longer in the backup"); fi ;;
        esac
    done

    # Restored already: whatever is there now was made since.
    if [[ -e $dir/restored ]] && ((${#steps[@]} || ${#conflicts[@]})); then
        die "$(tilde "$dir") was restored already ($(head -n 1 -- "$dir/restored" | tr -cd '0-9A-Z:-')), so what's there now isn't from that run; nothing was changed"
    fi

    if [[ -n $newer ]] && ((${#steps[@]})); then
        conflicts+=("a newer run isn't undone yet: restore $(tilde "$newer") first (the newest first)")
    fi
    # Taken out of place, but not checked since, or only partly deleted.
    local left_over="a stopped restore left what it was removing in $(tilde "$dir/removing"). It wasn't checked, so it may have changes made just before that, and may be incomplete: look through it before you delete it"
    if [[ -d $dir/removing && ! -L $dir/removing && -n $(find "$dir/removing" -mindepth 1 -print -quit) ]]; then
        notes+=("$left_over")
    fi

    # The order they're made in. First the link to the shell's folder, if the
    # run made one: from then on it can't be started the usual way. Then the
    # settings are moved, so if that fails nothing else has been removed yet.
    local -a first=() moves=() others_steps=() backs=()
    for s in "${steps[@]}"; do
        IFS=$US read -r what id path want to <<<"$s"
        if [[ $what == leftover || ( $what == remove && $path == "$TARGET" && $want == link:* ) ]]; then first+=("$s")
        elif [[ $what == archive ]]; then moves+=("$s")
        else others_steps+=("$s"); fi
        [[ $what == moveback ]] && backs+=("$path")
    done
    steps=("${first[@]}" "${moves[@]}" "${others_steps[@]}")

    # The shell's other settings, in the checkout, when it's linked there.
    local others=
    for id in "${ids[@]}"; do
        [[ ${I_TYPE[$id]} == link && ${I_PATH[$id]} == "$TARGET" ]] || continue
        for rel in "${SHELL_STATE[@]}"; do
            [[ $rel != panorama.json && -e $source/$rel && -z ${GONE[$source/$rel]-} ]] && others+=" $rel"
        done
    done
    [[ -z $others ]] || notes+=("other settings and notes of the shell's stay in $(tilde "$source"):$others")

    printf '\nRestoring %s:\n' "$(tilde "$dir")"
    for s in "${steps[@]}"; do
        IFS=$US read -r what id path want to <<<"$s"
        case $what in
            archive) printf '  keep %s in the backup folder: %s\n' "$(tilde "$path")" "$to" ;;
            leftover) printf '  remove the unfinished %s\n' "$(tilde "$path")" ;;
            rmdir) printf '  remove the folder %s\n' "$(tilde "$path")" ;;
            remove) printf '  remove %s\n' "$(tilde "$path")" ;;
            putback) printf '  put back %s\n' "$(tilde "$path")" ;;
            moveback) printf '  move %s back\n' "$(tilde "$path")" ;;
        esac
    done
    ((${#steps[@]})) || printf '  nothing to undo\n'
    ((${#notes[@]})) && printf '  -  %s\n' "${notes[@]}"
    printf '\nThis puts files back only: packages stay installed, and git changes stay.\n'
    if ((${#conflicts[@]})); then
        printf '\nNot restoring, so as not to undo changes made since:\n'
        printf '  -  %s\n' "${conflicts[@]}"
        printf 'Sort these out yourself (the backups are in %s), then run --restore again.\n' "$(tilde "$dir")"
        printf 'To keep your version of a file this run created, move it elsewhere first.\n'
    fi
    local running=
    # (Also with nothing left to undo, if a restore got that far but isn't
    # marked: the shell was running at its end.)
    if ((${#steps[@]})) || [[ -e $dir/restore.log && ! -e $dir/restored ]]; then running=$(shell_running "$source"); fi
    if [[ -n $running ]]; then
        printf '\nNot restoring while its files are in use:\n'
        while IFS= read -r s; do printf '  -  %s\n' "$s"; done <<<"$running"
    fi
    if [[ -n $running ]] || ((${#conflicts[@]})); then exit 1; fi
    ((DRY)) && { printf '\n(dry run: nothing was changed)\n'; exit 0; }
    if ((${#steps[@]} == 0)); then
        # Nothing to undo (a run stopped before its first change, say): it's
        # resolved, so the next install can go ahead.
        [[ -e $dir/restored ]] || date -u +%Y-%m-%dT%H:%M:%SZ >"$dir/restored" || die "couldn't mark $(tilde "$dir") restored"
        info "Nothing to undo: $(tilde "$dir") is marked restored."
        exit 0
    fi
    confirm "Restore?" || cancelled

    local log=$dir/restore.log again="run --restore again once it's sorted out"
    # private_dirs REL: make the folders for REL, in the backup folder.
    private_dirs() {
        local d=$dir rest=$1
        while [[ $rest == */* ]]; do
            d=$d/${rest%%/*}
            rest=${rest#*/}
            [[ -e $d || -L $d ]] || mkdir -m 700 -- "$d" || return 1
        done
        d=$(dest_bad "$dir" "$1")
        [[ -z $d ]] || { warn "$d"; return 1; }
    }
    if [[ -n $copied ]]; then
        t=$(mktemp -- "$dir/copied.tsv.XXXXXXXX") && printf '%s' "$copied" >"$t" && sync_file "$t" && mv -T -- "$t" "$dir/copied.tsv" ||
            die "couldn't write to $(tilde "$dir"); nothing was changed"
    fi
    for s in "${steps[@]}"; do
        IFS=$US read -r what id path want to <<<"$s"
        # Right before each change: that the shell isn't running, its folders,
        # its state, and its backup.
        pause "${path##*/}" "$what"
        running=$(shell_running "$source")
        [[ -z $running ]] || die "${running%%$'\n'*}; stopped before changing $(tilde "$path") ($again)"
        why=$(parents_bad "$path")
        [[ -z $why ]] || die "$why, so $(tilde "$path") isn't changed; stopped ($again)"
        case $what in
            rmdir) [[ -d $path && ! -L $path ]] ;;
            *) [[ $(state_of "$path") == "$want" ]] ;;
        esac || die "$(tilde "$path") changed while restoring, so it isn't changed; stopped ($again)"
        case $what in
            putback | moveback)
                [[ $(state_of "$dir/${I_BACKUP[$id]}") == "${I_BEFORE[$id]}" ]] ||
                    die "the backup of $(tilde "$path") changed while restoring; stopped ($again)" ;;
        esac
        printf '%s\t%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$what" "$path" >>"$log"
        case $what in
            leftover) rm -rf -- "${path:?}" ;;
            remove)
                # Out of reach first, with a rename into the backup folder,
                # and removed there once it's sure that what was moved is what
                # was checked: a change made in between isn't lost. (Not where
                # a rename can't work; then it's removed right away.)
                to=removing/$id
                t=1
                while [[ -e $dir/$to || -L $dir/$to ]]; do t=$((t + 1)); to=removing/$id.$t; done
                if can_rename_only && [[ -z $(dest_bad "$dir" "$to") ]] && same_mount "${path%/*}" "$dir" && private_dirs "$to" &&
                    { rename_only "$path" "$dir/$to"; [[ ! -e $path && ! -L $path && ( -e $dir/$to || -L $dir/$to ) ]]; }; then
                    seam "${path##*/}" removing
                    pause "${path##*/}" removing
                    if [[ $(state_of "$dir/$to") != "$want" ]]; then
                        rename_only "$dir/$to" "$path"
                        [[ -e $dir/$to || -L $dir/$to ]] && die "$(tilde "$path") changed while restoring: it's in $(tilde "$dir/$to") now; stopped ($again)"
                        die "$(tilde "$path") changed while restoring, so it's left there; stopped ($again)"
                    fi
                    rm -rf -- "${dir:?}/${to:?}"
                else
                    [[ $(state_of "$path") == "$want" ]] || die "$(tilde "$path") changed while restoring, so it isn't changed; stopped ($again)"
                    rm -rf -- "${path:?}"
                fi ;;
            rmdir) rmdir -- "$path" ;;
            archive)
                # Moved with one rename, never copied and never over anything,
                # to folders only you can use; what arrived is checked.
                private_dirs "$to" || die "$(tilde "$path") can't be moved to $(tilde "$dir/$to"); stopped ($again)"
                seam "${path##*/}" archive
                rename_only "$path" "$dir/$to"
                [[ ! -e $path && ! -L $path && ( -f $dir/$to || -d $dir/$to ) ]] ||
                    die "couldn't move $(tilde "$path") to $(tilde "$dir/$to") in one step; stopped ($again)"
                sync_file "$dir/$to"
                [[ $(state_of "$dir/$to") == "$want" ]] ||
                    die "$(tilde "$path") changed while it was moved: it's as it was then in $(tilde "$dir/$to"); stopped ($again)"
                seam "${path##*/}" archived ;;
            putback)
                # A new temporary file (created exclusively, and recorded in
                # restore.tsv before it's written), filled from the backup.
                local m=${I_BEFORE[$id]#file:} bk=$dir/${I_BACKUP[$id]}
                m=${m%%:*}
                t=$(mktemp -- "${path%/*}/.${path##*/}.nirvana-restore-XXXXXXXX") ||
                    die "couldn't create a temporary file next to $(tilde "$path"); stopped ($again)"
                printf 'temp\t%s\t%s\t%s\n' "$id" "$t" "$(state_of "$t")" >>"$rj" && sync_file "$rj" ||
                    { rm -f -- "$t"; die "couldn't write $(tilde "$rj"); stopped ($again)"; }
                { [[ -f $t && ! -L $t ]] && cat -- "$bk" >"$t" && chmod "$m" -- "$t" && touch -r "$bk" -- "$t" &&
                    [[ $(state_of "$t") == "${I_BEFORE[$id]}" ]]; } ||
                    { rm -f -- "$t"; die "couldn't put back $(tilde "$path"); stopped ($again)"; }
                printf 'temp\t%s\t%s\t%s\n' "$id" "$t" "${I_BEFORE[$id]}" >>"$rj" && sync_file "$rj" ||
                    { rm -f -- "$t"; die "couldn't write $(tilde "$rj"); stopped ($again)"; }
                # The state once more, right before the rename.
                [[ $(state_of "$path") == "$want" && -z $(parents_bad "$path") ]] ||
                    { rm -f -- "$t"; die "$(tilde "$path") changed while restoring, so it isn't changed; stopped ($again)"; }
                mv -T -- "$t" "$path" || { rm -f -- "$t"; die "couldn't put back $(tilde "$path"); stopped ($again)"; } ;;
            moveback)
                # Never over something that appeared: no-clobber, then checked.
                mv -Tn -- "$dir/${I_BACKUP[$id]}" "$path" 2>/dev/null
                [[ ! -e $dir/${I_BACKUP[$id]} && ! -L $dir/${I_BACKUP[$id]} ]] ||
                    die "couldn't move $(tilde "$path") back (something is in the way); stopped ($again)" ;;
        esac || die "couldn't $what $(tilde "$path"); stopped ($again)"
    done
    rmdir -- "$dir/removing" 2>/dev/null || true
    # Nothing keeps a program from starting while this runs, so look once more:
    # at what runs, and at what was moved (unless it's what was moved back).
    pause restore end
    running=$(shell_running "$source")
    [[ -z $running ]] || die "${running%%$'\n'*}. It was started while restoring, and may write its settings again: everything is undone, but $(tilde "$dir") isn't marked restored. Once that's quit, run --restore again to finish"
    for s in "${moves[@]}"; do
        IFS=$US read -r what id path want to <<<"$s"
        for t in "${backs[@]}"; do [[ $path == "$t" || $path == "$t"/* ]] && continue 2; done
        [[ ! -e $path && ! -L $path ]] ||
            die "$(tilde "$path") was written again while restoring: quit what writes it (the shell, or matugen), then run --restore again to finish"
    done
    date -u +%Y-%m-%dT%H:%M:%SZ >"$dir/restored"
    info "Restored. The backups stay in $(tilde "$dir") until you remove the folder."
    if [[ -d $dir/archive ]]; then
        info "It also has the shell's settings and colours as you had them, by their paths from your home: $(tilde "$dir/archive"). Copy out any you want before removing it."
    fi
    if [[ -d $dir/removing ]]; then warn "$left_over"; fi
}

# Which compositors to set up: the ones asked for, else the ones there are,
# else Hyprland.
ON_HYPR=0
ON_NIRI=0
case ${COMPOSITOR,,} in
    hyprland|hypr) ON_HYPR=1 ;;
    niri) ON_NIRI=1 ;;
    both) ON_HYPR=1 ON_NIRI=1 ;;
    '')
        if command -v Hyprland >/dev/null; then ON_HYPR=1; fi
        if command -v niri >/dev/null; then ON_NIRI=1; fi
        ((ON_HYPR || ON_NIRI)) || ON_HYPR=1 ;;
    *) die "--compositor takes hyprland, niri or both" ;;
esac

# The plan for an install.
plan_all() {
    plan_packages
    plan_fonts
    plan_config
    if [[ $MODE == copy ]]; then
        plan_text "$TARGET/.installed-rev" "$(git -C "$SRC_DIR" rev-parse HEAD 2>/dev/null || echo unknown)"$'\n' 644 \
            "record the revision copied" || true
    fi
    plan_helpers
    ((HYPR_FRESH)) && plan_hypr
    ((NIRI_FRESH)) && plan_niri
    ((NIRI && ON_NIRI)) && plan_niri_colours
    plan_matugen
    plan_ipc
    local c
    for c in hyprland niri; do
        [[ -z $(unchecked_runs "$c") ]] || note "the $c starter from an earlier run hasn't passed its compositor's check: it's checked again at the end"
    done
    plan_github
    plan_venvs
}

# Shown, agreed to, then made.
go_ahead() {
    show_plan
    if ((${#BLOCKS[@]})); then die "nothing was changed"; fi
    if ((DRY)); then printf '(dry run: nothing was changed)\n'; exit 0; fi
    ((${#ACT[@]})) || { info "Nothing to change"; return 0; }
    confirm "Make these changes?" || cancelled
    if [[ -n $NEED_REPLACE ]] && ! ((ASSUME_YES)); then
        # Asked on its own, even after the plan, since it moves your config aside.
        local reply
        read -rp "$NEED_REPLACE. Replace it (it's moved into the backup folder)? [y/N] " reply || reply=
        [[ $reply =~ ^([Yy]|[Yy][Ee][Ss])$ ]] || cancelled
    fi
    execute_plan
}

# ── Main ─────────────────────────────────────────────────────────────────────

if ((RESTORE)); then
    take_lock
    restore_main
    exit 0
fi

read_manifest
read_fonts

cat <<EOF
Nirvana Shell installer
  source:  $SRC_DIR
  target:  $TARGET ($MODE)
  compositor: $( ((ON_HYPR)) && printf 'Hyprland ' ; ((ON_NIRI)) && printf niri )
  packages: $( ((DEPS)) && echo yes || echo skipped )
  extras:   $( ((EXTRAS)) && echo yes || echo no )
EOF
take_lock
check_incomplete
plan_all
go_ahead
post_checks

if [[ -n $CONFIG_BAD ]]; then
    printf '\n'
    warn "Don't log in with that config yet: undo it as above, or correct it and run this again. Until it passes, every run checks it and stops here."
    ((FONTS_FAILED)) && warn "(No fonts were installed either: see above.)"
    exit 1
fi

printf '\nNext steps:\n'
if ((HYPR_FRESH || NIRI_FRESH)); then
    cat <<EOF
  *  Log into $( ((HYPR_FRESH)) && printf Hyprland; ((HYPR_FRESH && NIRI_FRESH)) && printf ' or '; ((NIRI_FRESH)) && printf niri ): the starter config starts the shell. SUPER + R opens the
     launcher and SUPER + Q a terminal; the other keys are in the config.
EOF
fi
if ((ON_HYPR && !HYPR_FRESH || ON_NIRI && !NIRI_FRESH)); then
    cat <<EOF
  *  A compositor config of your own is left as it is, with no keys or settings
     added: how to start the shell from it is above, under "Left for you".
EOF
fi
cat <<EOF
  *  Optional keys and settings to copy from, and the commands behind them:
       $(tilde "$TARGET")/references/README.md
     Without any keys: the bar's buttons open the launcher, the settings and
     the power menu; the edge line's System tab, the wallpaper picker.
EOF
cat <<EOF
  *  Put a wallpaper in ~/Pictures/wallpapers and run: setwall <file>
     This sets the wallpaper and generates colours with matugen.
  *  After adding IPC handlers or binds, refresh the notes drawer's
     "IPC Toggle" list with: ~/.config/quickshell/scripts/gen-ipc-commands.py
  *  Change the GitHub widget's user later with:
       qs ipc call github setUser <name>     (empty string disables it)
EOF
if ((${#UNCHECKED[@]})); then
    printf '\n'
    names=${UNCHECKED[*]}
    warn "Not checked yet: the starter config for ${names/ / and }, not being installed. Once it is, run this again before you log in: it's checked then."
fi
if ((FONTS_FAILED)); then
    printf '\n'
    warn "No fonts were installed: one couldn't be downloaded, or wasn't the file it should be (see above)."
    warn "Everything else is set up. Run this again to try the fonts again: it only does what's missing."
    warn "If a font keeps not being the file it should be, please report it: don't install it from there by hand."
    exit 1
fi
