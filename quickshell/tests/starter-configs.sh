#!/usr/bin/env bash
# Tests for the starter compositor configs, dotfiles-defaults/hypr/hyprland.lua
# and dotfiles-defaults/niri/config.kdl, together with the shell's own files
# they load (hypr/quickshell.lua, niri/quickshell.kdl), and for the reference
# files to copy keys from (quickshell/references). Read-only: everything it
# writes goes to a temporary folder.
#
#     quickshell/tests/starter-configs.sh
#     NIRVANA_STARTERS_STRICT=1 quickshell/tests/starter-configs.sh   (CI)
#
# Text checks run anywhere (bash, awk, grep, sed):
#   - no graphics-vendor, monitor or device settings, nor left-handed input;
#   - opaque windows, and no window rules for particular apps;
#   - no clipboard history started at login;
#   - SUPER + L (Mod+L) left free for screen locking;
#   - nothing started at login but the shell;
#   - the active keys are exactly the agreed basic ones (KEYS below), and the
#     shell's own files bind none;
#   - with every optional key of a starter turned on, none is bound twice,
#     and each passes the checks on commands below; the reference files too;
#   - what changes the compositor while the shell runs is off as shipped;
#   - every program a key or autostart runs is in DEPS below, named in the
#     starter's own comments, and installed by install.sh; every shell
#     script one runs exists and is executable; every `qs ipc call TARGET
#     FUNCTION` names a handler and function the shell has, with as many
#     arguments as it takes (the commands in references/README.md too);
#     nothing is started through os.execute or io.popen.
# Evaluated checks, when the tools are there (all required when
# NIRVANA_STARTERS_STRICT=1):
#   - lua: the Hyprland config is run through scripts/keybinds-probe.lua,
#     with Hyprland's API stubs when installed (strict: required), so loops
#     and variables come out resolved: no key bound twice, SUPER + L free,
#     and every command it binds is one the text checks saw; and through
#     tests/hypr-starts.lua, so every command it starts (as it loads, or in
#     its callbacks) is one the text checks saw too;
#   - Hyprland: `Hyprland --verify-config` on the starter, on it with every
#     optional key on, and on the reference file (not as root: it refuses);
#   - niri: `niri validate` on the same three;
#   - no key bound twice in the niri files (text, always).
# Seeding (that existing configs are never touched) is tested by
# quickshell/tests/installer.sh, which runs the installer itself.
#
# Exits 0 if all pass, 1 if a check failed, 2 if it couldn't check (a tool
# strict mode needs is missing, or the manifest has no packages for a part). It reads the configs as text where it can't run them, so it
# accepts only the plain forms the starters use (string literals, local
# variables); anything else in a key's command is a failure to read, not
# a pass.
set -u
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
STRICT=${NIRVANA_STARTERS_STRICT:-0}
HYPR_START=$ROOT/dotfiles-defaults/hypr/hyprland.lua
HYPR_SHELL=$ROOT/hypr/quickshell.lua
NIRI_START=$ROOT/dotfiles-defaults/niri/config.kdl
NIRI_SHELL=$ROOT/niri/quickshell.kdl
HYPR_REF=$ROOT/quickshell/references/hyprland.lua
NIRI_REF=$ROOT/quickshell/references/niri.kdl
REF_DOC=$ROOT/quickshell/references/README.md
MANIFEST=$ROOT/quickshell/dependencies.txt
SCRIPTS=$ROOT/quickshell/scripts

# The keys that are on in a new config: these, and no others.
KEYS=(SUPER+{Q,C,R,V,F,M,LEFT,RIGHT,UP,DOWN} SUPER+{0..9} SHIFT+SUPER+{0..9}
    PRINT SHIFT+PRINT CTRL+PRINT
    XF86AUDIO{RAISEVOLUME,LOWERVOLUME,MUTE,NEXT,PREV,PLAY,PAUSE} XF86MONBRIGHTNESS{UP,DOWN})
HYPR_KEYS=("${KEYS[@]}" SUPER+MOUSE:{272,273})
NIRI_KEYS=("${KEYS[@]}" ALT+PRINT SUPER+ESCAPE)

# What the keys and autostarts may run, and the package each comes from.
# Each must be installed by install.sh (for its compositor). The shell's own
# scripts are checked separately (they exist, and are executable).
DEPS=(
    kitty:kitty
    wpctl:wireplumber
    brightnessctl:brightnessctl
    playerctl:playerctl
    qs:quickshell
    quickshell:quickshell
)
# The shell itself: allowed without being named in a starter's comments.
SELF=(qs quickshell)
# Wrappers whose arguments are the command (the shell's qs-nothp too).
WRAPPERS=(exec env setsid nohup)

W=$(mktemp -d) || exit 2
trap 'rm -rf -- "$W"' EXIT
n=0 bad=0
ok() { n=$((n + 1)); echo "ok   $*"; }
fail() { n=$((n + 1)); bad=1; echo "FAIL $*"; }
cant() { echo "couldn't check: $*" >&2; exit 2; }
none() { # NAME OUTPUT-OF-A-SEARCH: ok if empty
    if [[ -z $2 ]]; then ok "$1"; else fail "$1"; sed 's/^/     /' <<<"$2"; fi
}
check() { # check NAME COMMAND...: ok if COMMAND succeeds
    local name=$1; shift
    if "$@"; then ok "$name"; else fail "$name"; fi
}
# Every tool it uses, so none missing can make a comparison come out equal.
for c in awk grep sed sort uniq cut paste tr wc head tail cat cp mkdir find cmp stat readlink \
    sha256sum xargs comm diff touch chmod ln realpath dirname env; do
    command -v "$c" >/dev/null || cant "$c is not installed"
done
printf 'x\n' | grep -qP '\Qx\E' 2>/dev/null || cant "grep can't match Perl-style patterns (grep -P)"
for f in "$HYPR_START" "$HYPR_SHELL" "$NIRI_START" "$NIRI_SHELL" "$HYPR_REF" "$NIRI_REF" "$REF_DOC" "$MANIFEST"; do
    [[ -r $f ]] || cant "$f not found"
done

# ── Reading the files ────────────────────────────────────────────────────────
# Each file is split, line for line, into its code (comments blanked), its
# shape (code with strings emptied, for braces and keys) and its comments.

split_lua() { # FILE PREFIX
    awk -v code="$2.code" -v shape="$2.shape" -v com="$2.com" '
    BEGIN { lc = 0; ls = 0 }   # in a --[[ ]] comment / a [[ ]] string
    {
        c = ""; s = ""; m = ""; line = $0; i = 1; L = length(line)
        while (i <= L) {
            ch = substr(line, i, 1); two = substr(line, i, 2)
            if (lc) { if (two == "]]") { lc = 0; i += 2 } else { m = m ch; i++ } continue }
            if (ls) { if (two == "]]") { ls = 0; c = c "]]"; s = s "]]"; i += 2 } else { c = c ch; i++ } continue }
            if (two == "--") {
                if (substr(line, i + 2, 2) == "[[") { lc = 1; i += 4; continue }
                m = m substr(line, i + 2); break
            }
            if (two == "[[") { ls = 1; c = c "[["; s = s "[["; i += 2; continue }
            if (ch == "\"" || ch == "\047") {
                q = ch; j = i + 1
                while (j <= L && substr(line, j, 1) != q) { if (substr(line, j, 1) == "\\") j++; j++ }
                c = c substr(line, i, j - i + 1); s = s q q; i = j + 1; continue
            }
            c = c ch; s = s ch; i++
        }
        print c > code; print s > shape; print m > com
    }' "$1"
}

# KDL's /- comments out what follows it: a whole node (to the end of its
# line, its `;`, or its children's closing brace) when it starts the node,
# or a children block (`node /-{ ... }`) after it. A /- before an argument
# or a property can't be read here, and is written to PREFIX.bad.
split_kdl() { # FILE PREFIX
    awk -v code="$2.code" -v shape="$2.shape" -v com="$2.com" -v bad="$2.bad" '
    BEGIN { bc = 0; sd = 0; sdd = 0; sdt = 0; printf "" > bad }
    {
        c = ""; s = ""; m = ""; line = $0; i = 1; L = length(line); seg = ""
        while (i <= L) {
            ch = substr(line, i, 1); two = substr(line, i, 2)
            if (bc) { if (two == "*/") { bc = 0; i += 2 } else { m = m ch; i++ } continue }
            if (two == "/*") { bc = 1; i += 2; continue }
            if (two == "//") { m = m substr(line, i + 2); break }
            str = ""
            if (ch == "\"") {
                j = i + 1
                while (j <= L && substr(line, j, 1) != "\"") { if (substr(line, j, 1) == "\\") j++; j++ }
                str = substr(line, i, j - i + 1)
            } else if (match(substr(line, i), /^r#*"/)) {
                h = substr(line, i + 1, RLENGTH - 2); rest = substr(line, i + RLENGTH)
                k = index(rest, "\"" h)
                str = (k ? substr(line, i, RLENGTH + k + length(h)) : substr(line, i))
            }
            if (sd) {   # skipping what a /- commented out
                if (str != "") { m = m str; i += length(str); sdt = 1; continue }
                i++
                if (ch == "{") { sdd++; sdt = 1; m = m ch }
                else if (ch == "}" && sdd > 0) { m = m ch; if (--sdd == 0) sd = 0 }
                else if (ch == "}") { sd = 0; c = c ch; s = s ch; seg = "" }   # the parent closes: keep it
                else if (ch == ";" && sdd == 0) { sd = 0; m = m ch }
                else { m = m ch; if (ch !~ /[[:space:]]/) sdt = 1 }
                continue
            }
            if (two == "/-") {
                rest = substr(line, i + 2); sub(/^[[:space:]]*/, "", rest)
                if (seg ~ /^[[:space:]]*$/ || substr(rest, 1, 1) == "{") { sd = 1; sdd = 0; sdt = 0 }
                else print NR > bad
                m = m "/-"; i += 2; continue
            }
            if (str != "") { c = c str; s = s "\"\""; seg = seg str; i += length(str); continue }
            c = c ch; s = s ch; i++
            if (ch == ";" || ch == "{" || ch == "}") seg = ""; else seg = seg ch
        }
        if (sd && sdd == 0 && sdt) sd = 0   # a node ends with its line
        print c > code; print s > shape; print m > com
    }' "$1"
}

# The starters with every optional key turned on, as someone would.
sed -E 's/^-- (hl\.bind\()/\1/' "$HYPR_START" >"$W/all.lua"
sed -E 's,^    // ([A-Za-z0-9+]+ [^{]*\{.*\})$,    \1,' "$NIRI_START" >"$W/all.kdl"

split_lua "$HYPR_START" "$W/hs"
split_lua "$HYPR_SHELL" "$W/hq"
split_lua "$HYPR_REF" "$W/hr"
split_lua "$W/all.lua" "$W/ha"
split_kdl "$NIRI_START" "$W/ns"
split_kdl "$NIRI_SHELL" "$W/nq"
split_kdl "$NIRI_REF" "$W/nr"
split_kdl "$W/all.kdl" "$W/na"
slashdash_ok() {
    local p r=0
    for p in ns:config.kdl nq:niri/quickshell.kdl nr:references/niri.kdl; do
        while IFS= read -r l; do echo "     ${p#*:}:$l: a /- before an argument or property"; r=1; done <"$W/${p%%:*}.bad"
    done
    return $r
}

# Lines of code matching an extended regex, as "FILE:LINE: text".
code_has() { # PREFIX NAME REGEX [grep options]
    grep -nE ${4-} -- "$3" "$1.code" | sed "s|^|$2:|"
}

# What install.sh installs, from the manifest it installs from: always (the
# base and shell groups), and for each compositor.
manifest_group() { awk -v g="$1" '$1 == "pkg" && $2 == g && $4 == "official" { print $3 }' "$MANIFEST"; }
manifest_group base >"$W/base-pkgs"
manifest_group shell >>"$W/base-pkgs"
manifest_group hyprland >"$W/HYPR_PKGS"
manifest_group niri >"$W/NIRI_PKGS"
for l in base-pkgs HYPR_PKGS NIRI_PKGS; do
    [[ -s $W/$l ]] || cant "the manifest has no packages for $l"
done

# ── Commands ─────────────────────────────────────────────────────────────────
# Each command a key or autostart runs, one per line, as "KIND<TAB>COMMAND"
# (KIND: bind or start), into PREFIX.cmds; what can't be read, as failures.

lua_local() { # PREFIX NAME: the string a `local NAME = "..."` holds
    sed -nE "s/^[[:space:]]*local[[:space:]]+$2[[:space:]]*=[[:space:]]*\"([^\"\\\\]*)\"[[:space:]]*\$/\\1/p" "$1.code" | head -n 1
}

# Every mention of exec_cmd must be hl.exec_cmd(...) (run as the config
# loads, or in its callbacks: KIND start) or hl.dsp.exec_cmd(...) (a key:
# KIND bind), spaces allowed around the dots and before the brackets, with
# one string, `os.getenv("HOME") .. "string"` or a local string variable
# inside, on one line. Anything else is a failure to read.
lua_commands() { # PREFIX NAME
    local p=$1 name=$2 line code rest before after prefix kind cmd v
    : >"$p.cmds"
    while IFS= read -r line; do
        code=${line#*:}
        rest=$code
        while [[ $rest == *exec_cmd* ]]; do
            before=${rest%%exec_cmd*}
            after=${rest#*exec_cmd}
            rest=$after
            [[ $before =~ [A-Za-z0-9_]$ || $after =~ ^[A-Za-z0-9_] ]] && continue # another word
            prefix=$(sed -E 's/[[:space:]]*\.[[:space:]]*/./g; s/[[:space:]]+$//' <<<"$before")
            if [[ $prefix =~ (^|[^A-Za-z0-9_.])hl\.dsp\.$ ]]; then
                kind=bind
            elif [[ $prefix =~ (^|[^A-Za-z0-9_.])hl\.$ ]]; then
                kind=start
            else
                fail "$name:${line%%:*}: exec_cmd used in a way this test can't read; call hl.exec_cmd(...) or hl.dsp.exec_cmd(...): ${code:0:80}"
                continue
            fi
            if [[ $after =~ ^[[:space:]]*\([[:space:]]*\"([^\"\\]*)\"[[:space:]]*\)(.*)$ ]]; then
                cmd=${BASH_REMATCH[1]} rest=${BASH_REMATCH[2]}
            elif [[ $after =~ ^[[:space:]]*\([[:space:]]*os[[:space:]]*\.[[:space:]]*getenv[[:space:]]*\([[:space:]]*\"HOME\"[[:space:]]*\)[[:space:]]*\.\.[[:space:]]*\"(/[^\"\\]*)\"[[:space:]]*\)(.*)$ ]]; then
                cmd="~${BASH_REMATCH[1]}" rest=${BASH_REMATCH[2]}
            elif [[ $after =~ ^[[:space:]]*\([[:space:]]*([A-Za-z_][A-Za-z0-9_]*)[[:space:]]*\)(.*)$ ]] &&
                v=$(lua_local "$p" "${BASH_REMATCH[1]}") && [[ -n $v ]]; then
                cmd=$v rest=${BASH_REMATCH[2]}
            else
                fail "$name:${line%%:*}: a command this test can't read; write it as a string, on one line: exec_cmd${after:0:60}"
                continue
            fi
            printf '%s\t%s\n' "$kind" "$cmd" >>"$p.cmds"
        done
    done < <(grep -n 'exec_cmd' "$p.code")
}

kdl_commands() { # PREFIX NAME
    local p=$1 name=$2 line code rest node args kind cmd
    : >"$p.cmds"
    while IFS= read -r line; do
        code=${line#*:}
        rest=$code
        while [[ $rest =~ (^|[[:space:]{;])(spawn(-sh)?(-at-startup)?)[[:space:]]+(.*)$ ]]; do
            node=${BASH_REMATCH[2]}
            rest=${BASH_REMATCH[5]}
            [[ $node == *-at-startup ]] && kind=start || kind=bind
            args=()
            while [[ $rest =~ ^\"([^\"\\]*)\"[[:space:]]*(.*)$ ]]; do
                args+=("${BASH_REMATCH[1]}")
                rest=${BASH_REMATCH[2]}
            done
            if ((${#args[@]} == 0)) || [[ $rest =~ ^[^\;}]*[\"#] ]]; then
                fail "$name:${line%%:*}: a $node this test can't read; use plain strings: ${code:0:80}"
                break
            fi
            if [[ $node == spawn-sh* ]]; then
                ((${#args[@]} == 1)) || { fail "$name:${line%%:*}: $node takes one string: $code"; break; }
                cmd=${args[0]}
            else
                cmd="${args[*]}" # spawn "prog" "arg"...: run as words
            fi
            printf '%s\t%s\n' "$kind" "$cmd" >>"$p.cmds"
        done
    done < <(grep -nE '(^|[[:space:]{;])spawn' "$p.code")
}

lua_commands "$W/hs" "hyprland.lua"
lua_commands "$W/hq" "hypr/quickshell.lua"
lua_commands "$W/hr" "references/hyprland.lua"
lua_commands "$W/ha" "hyprland.lua, optional keys on"
kdl_commands "$W/ns" "config.kdl"
kdl_commands "$W/nq" "niri/quickshell.kdl"
kdl_commands "$W/nr" "references/niri.kdl"
kdl_commands "$W/na" "config.kdl, optional keys on"

# The programs and scripts a shell command runs: "prog NAME" or
# "script NAME" lines, or "bad WHY".
programs_of() {
    local cmd=$1 seg w words i
    cmd=${cmd//'$('/;}
    cmd=${cmd//'`'/;}
    cmd=${cmd//'&&'/;}
    cmd=${cmd//'||'/;}
    cmd=${cmd//|/;}
    cmd=${cmd//&/;}
    IFS=';' read -ra segs <<<"$cmd"
    for seg in "${segs[@]}"; do
        read -ra words <<<"$seg"
        i=0
        while ((i < ${#words[@]})); do
            w=${words[i]}
            if [[ $w =~ ^[A-Za-z_][A-Za-z0-9_]*= ]] || [[ " ${WRAPPERS[*]} " == *" $w "* ]]; then
                i=$((i + 1)); continue
            fi
            if [[ $w =~ ^(~|\$HOME|\$\{HOME\})/\.config/quickshell/scripts/([A-Za-z0-9._-]+)$ ]]; then
                echo "script ${BASH_REMATCH[2]}"
                # qs-nothp runs its arguments
                [[ ${BASH_REMATCH[2]} == qs-nothp ]] && { i=$((i + 1)); continue; }
            elif [[ $w == */* || $w == ~* || $w == \$* ]]; then
                echo "bad runs a program by path or variable: $w"
            else
                echo "prog $w"
            fi
            break
        done
    done
}

NOT_EXEC='(^|[^A-Za-z0-9_])(os[[:space:]]*\.[[:space:]]*execute|io[[:space:]]*\.[[:space:]]*popen)([^A-Za-z0-9_]|$)'
dep_pkg() { local d; for d in "${DEPS[@]}"; do [[ ${d%%:*} == "$1" ]] && { echo "${d#*:}"; return 0; }; done; return 1; }
is_self() { [[ " ${SELF[*]} " == *" $1 "* ]]; }

# commands_ok PREFIX NAME COMPOSITOR-LIST DOC-PREFIX: every program known,
# documented (in DOC-PREFIX's comments, for the starters) and installed.
commands_ok() {
    local p=$1 name=$2 list=$3 doc=$4 kind cmd what x pkg seen=0
    while IFS=$'\t' read -r kind cmd; do
        seen=1
        while read -r what x; do
            case $what in
                bad) fail "$name: '$cmd' $x" ;;
                script)
                    [[ -f $SCRIPTS/$x && -x $SCRIPTS/$x ]] || fail "$name: '$cmd' runs scripts/$x, which isn't an executable script in the shell"
                    ;;
                prog)
                    if ! pkg=$(dep_pkg "$x"); then
                        fail "$name: '$cmd' runs $x, which isn't in this test's DEPS (add it, with its package, if the starter should run it)"
                    elif ! grep -qxF -- "$pkg" "$W/base-pkgs" && ! grep -qxF -- "$pkg" "$W/$list"; then
                        fail "$name: '$cmd' needs $pkg, which install.sh doesn't install (it's not in dependencies.txt for this compositor)"
                    elif [[ -n $doc ]] && ! is_self "$x" && ! grep -qwF -- "$x" "$doc.com"; then
                        fail "$name: '$cmd' runs $x, which the starter's comments don't mention"
                    elif [[ -n $doc ]] && ! is_self "$x" && [[ $pkg != "$x" ]] && ! grep -qwF -- "$pkg" "$doc.com"; then
                        fail "$name: '$cmd' needs $pkg, which the starter's comments don't mention"
                    fi
                    ;;
            esac
        done < <(programs_of "$cmd")
    done <"$p.cmds"
    ((seen)) || fail "$name: no commands found at all (the test can't read the file)"
}

echo "## Commands and their dependencies"
before=$bad
commands_ok "$W/hs" "hyprland.lua" HYPR_PKGS "$W/hs"
commands_ok "$W/hr" "references/hyprland.lua" HYPR_PKGS ""
commands_ok "$W/ha" "hyprland.lua, optional keys on" HYPR_PKGS "$W/ha"
commands_ok "$W/ns" "config.kdl" NIRI_PKGS "$W/ns"
commands_ok "$W/nr" "references/niri.kdl" NIRI_PKGS ""
commands_ok "$W/na" "config.kdl, optional keys on" NIRI_PKGS "$W/na"
((bad == before)) && ok "every key and autostart runs a known, installed, documented program or shell script"
check "niri files: every /- comment can be read" slashdash_ok
none "Hyprland files start nothing through os.execute or io.popen" \
    "$( { code_has "$W/hs" hyprland.lua "$NOT_EXEC"; code_has "$W/hq" hypr/quickshell.lua "$NOT_EXEC"; } )"

# Every `qs ipc call TARGET FUNCTION ARGS` names an IpcHandler in the shell's
# QML (the standalone packages under packaging/ left out), a function it has,
# and as many arguments as it takes: Quickshell refuses any other number.
find "$ROOT/quickshell" -path "$ROOT/quickshell/packaging" -prune -o -name '*.qml' -print0 | sort -z | xargs -0r awk '
    FNR == 1 { depth = 0; inh = 0 }
    /IpcHandler[[:space:]]*\{/ { inh = 1; d = depth; t = "" }
    inh && match($0, /target:[[:space:]]*"[^"]+"/) { t = substr($0, RSTART, RLENGTH); sub(/^target:[[:space:]]*"/, "", t); sub(/"$/, "", t) }
    inh && t != "" && match($0, /function[[:space:]]+[A-Za-z0-9_]+[[:space:]]*\(/) {
        f = substr($0, RSTART, RLENGTH); a = substr($0, RSTART + RLENGTH)
        sub(/^function[[:space:]]+/, "", f); sub(/[[:space:]]*\($/, "", f)
        typed = (a ~ /^[^)]*\)[[:space:]]*:/) ? "typed" : "untyped"
        sub(/\).*/, "", a); gsub(/[[:space:]]/, "", a)
        print t " " f " " (a == "" ? 0 : split(a, parts, ",")) " " typed
    }
    { o = gsub(/\{/, "{"); c = gsub(/\}/, "}"); depth += o - c; if (inh && depth <= d) inh = 0 }
' | sort -u >"$W/ipc"
grep -qx 'screenRecord toggle 0 typed' "$W/ipc" || cant "found no IpcHandler for screenRecord in the shell's QML"
none "every IPC function declares its return type" "$(sed -n 's/^\(.*\) [0-9]* untyped$/     \1/p' "$W/ipc")"
# ipc_call NAME COMMAND: complains unless COMMAND, if it's an IPC call, works.
ipc_call() {
    local -a w
    local takes
    [[ $2 =~ ^(qs|quickshell)([[:space:]]+-c[[:space:]]+[^[:space:]]+)?[[:space:]]+ipc[[:space:]]+call[[:space:]]+(.*)$ ]] || return 0
    read -ra w <<<"${BASH_REMATCH[3]}"
    takes=$(awk -v t="${w[0]-}" -v f="${w[1]-}" '$1 == t && $2 == f { print $3; exit }' "$W/ipc")
    if [[ -z $takes ]]; then
        echo "     $1: '$2': the shell has no ${w[0]-}.${w[1]-}()"; return 1
    elif ((${#w[@]} - 2 != takes)); then
        echo "     $1: '$2': ${w[0]}.${w[1]}() takes $takes arguments"; return 1
    fi
}
ipc_ok() {
    local p name kind cmd r=0
    for p in hs:hyprland.lua hr:references/hyprland.lua ha:"hyprland.lua, optional keys on" \
        ns:config.kdl nr:references/niri.kdl na:"config.kdl, optional keys on"; do
        name=${p#*:}
        while IFS=$'\t' read -r kind cmd; do ipc_call "$name" "$cmd" || r=1; done <"$W/${p%%:*}.cmds"
    done
    return $r
}
check "every qs ipc call names a handler and function the shell has, with its arguments" ipc_ok
doc_ok() {
    local cmd r=0 seen=0
    while IFS= read -r cmd; do seen=1; ipc_call references/README.md "$cmd" || r=1; done < <(grep -oE '`qs ipc call [^`]+`' "$REF_DOC" | tr -d '`')
    ((seen && r == 0))
}
check "so does every one in references/README.md" doc_ok

# Autostart: the shell only.
starts() { awk -F'\t' '$1 == "start" { print $2 }' "$1.cmds"; }
only_shell_starts() {
    local p=$1 cmd r=0
    [[ -n $(starts "$p") ]] || return 1
    while IFS= read -r cmd; do
        [[ $cmd =~ ^(exec[[:space:]]+)?~/\.config/quickshell/scripts/qs-nothp[[:space:]]+qs$ ]] || { echo "     starts: $cmd"; r=1; }
    done < <(starts "$p")
    return $r
}
check "hyprland.lua starts nothing at login but the shell" only_shell_starts "$W/hs"
check "config.kdl starts nothing at login but the shell" only_shell_starts "$W/ns"
check "the shell's own files run nothing, from a key or at login" eval '[[ ! -s $W/hq.cmds && ! -s $W/nq.cmds ]]'
check "the reference files start nothing at login" eval '[[ -z $(starts "$W/hr")$(starts "$W/nr") ]]'

# ── Hardware, devices, input ─────────────────────────────────────────────────
echo "## Hardware-neutral"
GPU='nvidia|nouveau|amdgpu|radeon|i915|LIBVA_DRIVER_NAME|VDPAU_DRIVER|GBM_BACKEND|__GLX_VENDOR|__GL_|__NV_|NVD_BACKEND|WLR_NO_HARDWARE_CURSORS|WLR_DRM_DEVICES|AQ_DRM_DEVICES|AQ_MGPU|DRI_PRIME|prime-run|optimus'
none "no graphics-vendor settings in hyprland.lua" "$(code_has "$W/hs" hyprland.lua "$GPU" -i)"
none "no graphics-vendor settings in config.kdl" "$(code_has "$W/ns" config.kdl "$GPU" -i)"
none "no device or monitor settings in hyprland.lua" "$(code_has "$W/hs" hyprland.lua 'hl\.(device|monitor)[[:space:]]*\(')"
none "no output or device settings in config.kdl" "$(code_has "$W/ns" config.kdl '(^|[[:space:]{])(output|map-to-output|tablet|touch)([[:space:]{]|$)')"
none "no left-handed input in hyprland.lua" "$(code_has "$W/hs" hyprland.lua 'left_handed[[:space:]]*=[[:space:]]*true')"
none "no left-handed input in config.kdl" "$(code_has "$W/ns" config.kdl 'left-handed')"
none "no home folders but the shell's in hyprland.lua" "$(code_has "$W/hs" hyprland.lua '(~|\$HOME|"HOME"\)[^"]*")/' | grep -vE '(~|\$HOME|"HOME"\)[[:space:]]*\.\.[[:space:]]*")/\.config/quickshell/scripts/')"
none "no home folders but the shell's in config.kdl" "$(code_has "$W/ns" config.kdl '(~|\$HOME)/' | grep -vE '(~|\$HOME)/\.config/quickshell/scripts/')"

# ── Look ─────────────────────────────────────────────────────────────────────
echo "## Opaque windows, no app rules"
opacity_ok() {
    local bad_lines
    bad_lines=$(grep -nE 'opacity' "$W/hs.code" | grep -vE '^[0-9]+:[[:space:]]*(active|inactive|fullscreen)_opacity[[:space:]]*=[[:space:]]*1(\.0+)?[[:space:]]*,?[[:space:]]*$')
    [[ -z $bad_lines ]] || { sed 's/^/     hyprland.lua:/' <<<"$bad_lines"; return 1; }
    grep -qE '^[[:space:]]*active_opacity[[:space:]]*=[[:space:]]*1(\.0+)?' "$W/hs.code" &&
        grep -qE '^[[:space:]]*inactive_opacity[[:space:]]*=[[:space:]]*1(\.0+)?' "$W/hs.code"
}
check "hyprland.lua: windows fully opaque, active and inactive" opacity_ok
none "config.kdl: no opacity settings" "$(code_has "$W/ns" config.kdl '(^|[[:space:]])opacity([[:space:]]|$)')"
none "hyprland.lua: window rules only for all windows" "$(code_has "$W/hs" hyprland.lua '(class|title|initial_class|initial_title|tag|xdg_tag)[[:space:]]*=[[:space:]]*"' | grep -vE 'class[[:space:]]*=[[:space:]]*"\.\*"')"
kdl_rules_ok() {
    local line r=0
    while IFS= read -r line; do
        [[ ${line#*:} =~ ^[[:space:]]*match[[:space:]]+app-id=r#\"firefox\$\"#[[:space:]]+title=\"\^Picture-in-Picture\$\"[[:space:]]*$ ]] ||
            { echo "     config.kdl:$line"; r=1; }
    done < <(grep -nE '(^|[[:space:]])match([[:space:]]|$)' "$W/ns.code")
    return $r
}
check "config.kdl: window rules only for all windows, and picture-in-picture" kdl_rules_ok

echo "## No clipboard history at login"
CLIP='cliphist|wl-paste|wl-clip-persist|clipman|clipse|copyq|cliphist'
none "hyprland.lua starts no clipboard history" "$(code_has "$W/hs" hyprland.lua "$CLIP")"
none "config.kdl starts no clipboard history" "$(code_has "$W/ns" config.kdl "$CLIP")"

# ── Keys ─────────────────────────────────────────────────────────────────────
echo "## Keys"
# Keys as one form: modifiers sorted and upper case (Mod and Super alike).
norm_key() {
    local k=${1^^} part key
    local -a parts mods=()
    k=${k// /}
    IFS='+' read -ra parts <<<"$k"
    key=${parts[-1]}
    for part in "${parts[@]:0:${#parts[@]}-1}"; do
        case $part in MOD | SUPER | WIN | LOGO | MOD4) part=SUPER ;; CONTROL) part=CTRL ;; esac
        mods+=("$part")
    done
    if ((${#mods[@]})); then
        printf '%s+%s\n' "$(printf '%s\n' "${mods[@]}" | sort -u | paste -sd+)" "$key"
    else
        printf '%s\n' "$key"
    fi
}

# niri: the binds at the top level of `binds { }`, by file and line.
kdl_binds() { # PREFIX NAME
    awk -v name="$2" '
    {
        line = $0
        if (depth == 0 && line ~ /^[[:space:]]*binds[[:space:]]*\{/) { inb = 1 }
        else if (inb && depth == 1 && match(line, /^[[:space:]]*[A-Za-z0-9_+]+/)) {
            k = substr(line, RSTART, RLENGTH); gsub(/[[:space:]]/, "", k); print k "\t" name ":" NR
        }
        n = gsub(/\{/, "{", line); m = gsub(/\}/, "}", line); depth += n - m
        if (depth == 0) inb = 0
    }' "$1.shape"
}
{ kdl_binds "$W/ns" config.kdl; kdl_binds "$W/nq" niri/quickshell.kdl; } >"$W/niri-binds"
[[ -s $W/niri-binds ]] || cant "found no niri binds to check"
while IFS=$'\t' read -r k where; do printf '%s\t%s\n' "$(norm_key "$k")" "$where"; done <"$W/niri-binds" | sort >"$W/niri-keys"
dups() { cut -f1 "$1" | uniq -d | while IFS= read -r k; do grep -P "^\Q$k\E\t" "$1" | cut -f2 | paste -sd' ' | sed "s/^/     $k: /"; done; }
none "niri: no key bound twice (starter and shell file)" "$(dups "$W/niri-keys")"
# only_keys FILE KEY...: FILE (KEY<TAB>PLACE lines) has these keys, no others.
only_keys() {
    local f=$1; shift
    diff <(printf '%s\n' "$@" | sort) <(cut -f1 "$f" | sort) | sed -nE 's/^< (.*)/     not bound: \1/p; s/^> (.*)/     not a basic key: \1/p'
}
none "niri: the basic keys are on, and no others" "$(only_keys "$W/niri-keys" "${NIRI_KEYS[@]}")"
none "niri: the shell's own file binds no key" "$(grep -E '(^|[[:space:]])(binds|recent-windows)([[:space:]{]|$)' "$W/nq.shape")"
keys_of() { "$1" "$2" "$3" | while IFS=$'\t' read -r k where; do printf '%s\t%s\n' "$(norm_key "$k")" "$where"; done | sort; }
keys_of kdl_binds "$W/na" "config.kdl, optional keys on" >"$W/niri-all"
keys_of kdl_binds "$W/nr" references/niri.kdl >"$W/niri-ref"
none "niri: with every optional key on, none is bound twice" "$(dups "$W/niri-all")"
none "niri: no key bound twice in the reference file" "$(dups "$W/niri-ref")"
check "niri: the starter has optional keys, all off" eval '(($(wc -l <"$W/niri-all") > $(wc -l <"$W/niri-keys")))'
none "niri: the reference file's keys are the starter's, on or off" "$(comm -23 <(cut -f1 "$W/niri-ref" | sort) <(cut -f1 "$W/niri-all" | sort))"
none "niri: Mod+L free for screen locking" "$(grep -P '^SUPER\+L\t' "$W/niri-keys")"

# Hyprland, as text: the binds written as "KEYS" or mainMod .. "KEYS".
lua_keys() { # PREFIX NAME
    local mm line
    mm=$(lua_local "$1" mainMod)
    while IFS= read -r line; do
        if [[ ${line#*:} =~ hl\.bind\([[:space:]]*\"([^\"]+)\" ]]; then
            printf '%s\t%s\n' "${BASH_REMATCH[1]}" "$2:${line%%:*}"
        elif [[ -n $mm && ${line#*:} =~ hl\.bind\([[:space:]]*mainMod[[:space:]]*\.\.[[:space:]]*\"([^\"]+)\"[[:space:]]*, ]]; then
            printf '%s\t%s\n' "$mm${BASH_REMATCH[1]}" "$2:${line%%:*}"
        fi
    done < <(grep -n 'hl\.bind(' "$1.code")
}
{ lua_keys "$W/hs" hyprland.lua; lua_keys "$W/hq" hypr/quickshell.lua; } |
    while IFS=$'\t' read -r k where; do printf '%s\t%s\n' "$(norm_key "$k")" "$where"; done | sort >"$W/hypr-keys"
[[ -s $W/hypr-keys ]] || cant "found no Hyprland binds to check"
none "hyprland: SUPER + L free for screen locking (as written)" "$(grep -P '^SUPER\+L\t' "$W/hypr-keys")"
none "hyprland: no key bound twice (as written)" "$(dups "$W/hypr-keys")"
none "hyprland: the shell's own file binds no key" "$(grep -E 'bind' "$W/hq.code")"
# (The workspace keys are bound in a loop: only the evaluated check sees them.)
mapfile -t written < <(printf '%s\n' "${HYPR_KEYS[@]}" | grep -vE '\+[0-9]$')
none "hyprland: the basic keys are on, and no others (as written)" "$(only_keys "$W/hypr-keys" "${written[@]}")"
keys_of lua_keys "$W/ha" "hyprland.lua, optional keys on" >"$W/hypr-all"
keys_of lua_keys "$W/hr" references/hyprland.lua >"$W/hypr-ref"
none "hyprland: with every optional key on, none is bound twice" "$(dups "$W/hypr-all")"
none "hyprland: no key bound twice in the reference file" "$(dups "$W/hypr-ref")"
check "hyprland: the starter has optional keys, all off" eval '(($(wc -l <"$W/hypr-all") > $(wc -l <"$W/hypr-keys")))'
none "hyprland: the reference file's keys are the starter's, on or off" "$(comm -23 <(cut -f1 "$W/hypr-ref" | sort) <(cut -f1 "$W/hypr-all" | sort))"

# ── At runtime ───────────────────────────────────────────────────────────────
# What the shell can change in a running compositor is off until it's turned
# on: window styling and screen effects (Features), the panorama's workspace
# keys (its switching), night light. As text: the settings as shipped, and
# the built-in ones for when there's no settings file.
echo "## Nothing changed in the compositor unless turned on"
Q=$ROOT/quickshell
adapter() { sed -n '/JsonAdapter {/,/^ *}/p' "$Q/services/$1.qml"; }
# setting FILE NAME VALUE: FILE's adapter has `property TYPE NAME: VALUE`.
setting() { adapter "$1" | grep -qE "^ *property [a-z]+ $2: $3\$"; }
for x in windowStyling desktopEffects firefoxTheme workspaceDisc; do
    check "$x is off by default, and only features.json turns it on" setting Features "$x" false
done
check "night light is off by default" setting NightLight enabled false
check "the panorama leaves Hyprland's workspace keys alone by default" eval 'setting Panorama switching "\"\"" && setting Panorama transitions false && grep -qE "\"switching\": *\"hyprland\"" "$Q/panorama.json" && grep -qE "\"transitions\": *false" "$Q/panorama.json"'
none "no settings file is shipped that turns one on" "$(find "$Q/defaults" -name features.json -o -name windowlook.json -o -name nightlight.json -o -name panorama.json)"
# Another file that changes Hyprland's config at runtime has to be looked at,
# and added here, first.
none "only the known services change Hyprland's config at runtime" "$(grep -rlE '"hyprctl", "(eval|reload|keyword)"|hyprctl (eval|reload|keyword) ' --include='*.qml' "$Q" | sed "s|^$Q/||" | grep -vE '^packaging/' |
    grep -vxE 'services/(HyprOverrides|Panorama|Keybinds|DesktopTheme|WindowLook|Hyprland)\.qml' | sed 's/^/     /')"

# ── Evaluated ────────────────────────────────────────────────────────────────
echo "## Evaluated"
need() { # TOOL WHAT: in strict mode a missing tool can't be skipped
    command -v "$1" >/dev/null && return 0
    ((STRICT)) && cant "$1 is not installed (NIRVANA_STARTERS_STRICT=1 needs it, for $2)"
    echo "skip $2: no $1"
    return 1
}

if need lua "the Hyprland config run through the keybinds probe" && need jq "reading the probe's answer"; then
    stubs=
    for s in /usr/share/hypr/stubs/hl.meta.lua /usr/share/hyprland/stubs/hl.meta.lua \
        $(find /usr/share /usr/local/share -path '*hypr*' -name hl.meta.lua 2>/dev/null | sort | head -n 1); do
        [[ -r $s ]] && { stubs=$s; break; }
    done
    ((STRICT)) && [[ -z $stubs ]] && cant "Hyprland's API stubs (hl.meta.lua) aren't installed: install hyprland"
    cfg=$W/hypr
    mkdir "$cfg"
    cp "$HYPR_START" "$ROOT/dotfiles-defaults/hypr/colors.lua" "$HYPR_SHELL" "$cfg/"
    if lua "$SCRIPTS/keybinds-probe.lua" "$cfg" "$cfg/hyprland.lua" "${stubs:-/nonexistent}" >"$W/probe.json" 2>"$W/probe.err" &&
        jq -e 'type == "object" and (.ok | type) == "boolean" and ((.binds | type) == "array" or .binds == {})' "$W/probe.json" >/dev/null 2>&1; then
        if jq -e '.ok' "$W/probe.json" >/dev/null; then
            ok "the Hyprland config runs${stubs:+, every dispatcher checked against the Hyprland API stubs}"
        else
            fail "the Hyprland config fails to run: $(jq -r .error "$W/probe.json" | head -n 3)"
        fi
        ((STRICT)) && ! jq -e '.strict' "$W/probe.json" >/dev/null && fail "the probe didn't use Hyprland's API stubs"
        # (An empty list comes out as {}. The submap goes last: read merges
        # empty tab-separated fields.)
        jq -r '(.binds | arrays)[] | ["\(.file):\(.line)", .keys, (.submap // "")] | @tsv' "$W/probe.json" |
            while IFS=$'\t' read -r where k sub; do printf '%s\t%s\n' "$(norm_key "$k")${sub:+ in $sub}" "$where"; done | sort >"$W/hypr-eval"
        [[ -s $W/hypr-eval ]] && ok "the probe found $(wc -l <"$W/hypr-eval") Hyprland binds" || fail "the probe found no Hyprland binds"
        none "hyprland: no key bound twice (evaluated, loops included)" "$(dups "$W/hypr-eval")"
        none "hyprland: the basic keys are on, and no others (evaluated)" "$(only_keys "$W/hypr-eval" "${HYPR_KEYS[@]}")"
        none "hyprland: SUPER + L free for screen locking (evaluated)" "$(grep -P '^SUPER\+L\t' "$W/hypr-eval")"
        # Every command it binds is one the text checks read and checked.
        unread=$(jq -r '(.binds | arrays)[] | select(.dsp.path == "exec_cmd") | "\(.file)\t\(.dsp.args[0] | tostring)"' "$W/probe.json" |
            while IFS=$'\t' read -r file cmd; do
                case $file in (hyprland.lua) p=$W/hs ;; (quickshell.lua) p=$W/hq ;; (*) echo "     $file: $cmd"; continue ;; esac
                awk -F'\t' -v c="$cmd" '$1 == "bind" && $2 == c { f = 1 } END { exit !f }' "$p.cmds" || echo "     $file: $cmd"
            done)
        none "hyprland: every command bound was read and checked as text" "$unread"
    else
        fail "the keybinds probe didn't answer: $(head -c 300 "$W/probe.err")"
    fi

    # What it starts, as it loads and in its callbacks: each a command the
    # text checks read and checked, and nothing started another way.
    if env HOME=/nirvana-home lua "$ROOT/quickshell/tests/hypr-starts.lua" "$cfg" "$cfg/hyprland.lua" >"$W/starts.out" 2>"$W/starts.err" &&
        [[ $(tail -n 1 "$W/starts.out") == done ]]; then
        bad_starts=$(head -n -1 "$W/starts.out" | while IFS=$'\t' read -r kind file cmd; do
            cmd=${cmd/#\/nirvana-home\//\~/}
            case $kind in
                (start)
                    case $file in (hyprland.lua) p=$W/hs ;; (quickshell.lua) p=$W/hq ;; (*) echo "     $file: $cmd"; continue ;; esac
                    awk -F'\t' -v c="$cmd" '$1 == "start" && $2 == c { f = 1 } END { exit !f }' "$p.cmds" || echo "     $file: $cmd" ;;
                (other) echo "     $file: started another way: $cmd" ;;
                (*) echo "     $file: a callback failed: ${cmd:0:120}" ;;
            esac
        done)
        none "hyprland: every command started, as it loads or in callbacks, was read and checked as text" "$bad_starts"
        [[ $(grep -c '^start' "$W/starts.out") -ge 1 ]] && ok "hyprland: the shell is started ($(grep -c '^start' "$W/starts.out") command)" ||
            fail "hyprland: the config starts nothing (not even the shell)"
    else
        fail "the autostart run didn't finish: $(grep -m 1 '^error' "$W/starts.out" | cut -f3 | head -c 200)$(head -c 200 "$W/starts.err")"
    fi
fi

# The compositors' own checks, each config in a folder as it's installed.
if need Hyprland "Hyprland --verify-config on the Hyprland starter"; then
    if ((EUID == 0)); then
        ((STRICT)) && cant "Hyprland --verify-config refuses root: run this as an ordinary user"
        echo "skip Hyprland --verify-config: it refuses root"
    else
        mkdir -m 700 "$W/run"
        for c in "starter:$HYPR_START:the starter" "all:$W/all.lua:the starter, optional keys on" "ref:$HYPR_REF:the reference file"; do
            IFS=: read -r x f name <<<"$c"
            mkdir -p "$W/verify/$x"
            cp "$f" "$W/verify/$x/hyprland.lua"
            cp "$HYPR_SHELL" "$ROOT/dotfiles-defaults/hypr/colors.lua" "$W/verify/$x/"
            rc=0
            out=$(XDG_RUNTIME_DIR=$W/run Hyprland --verify-config -c "$W/verify/$x/hyprland.lua" 2>&1) || rc=$?
            if ((rc == 0)) && grep -q '^config ok' <<<"$out"; then
                ok "Hyprland --verify-config: $name"
            else
                fail "Hyprland --verify-config: $name (exit $rc): $(tail -n 12 <<<"$out")"
            fi
        done
    fi
fi

if need niri "niri validate on the niri starter"; then
    for c in "starter:$NIRI_START:the starter" "all:$W/all.kdl:the starter, optional keys on" "ref:$NIRI_REF:the reference file"; do
        IFS=: read -r x f name <<<"$c"
        mkdir -p "$W/niri/$x"
        cp "$f" "$W/niri/$x/config.kdl"
        cp "$NIRI_SHELL" "$W/niri/$x/"
        if out=$(niri validate -c "$W/niri/$x/config.kdl" 2>&1); then
            ok "niri validate: $name"
        else
            fail "niri validate: $name: $(tail -n 5 <<<"$out")"
        fi
    done
fi

echo
if ((bad)); then echo "$n checks: some FAILED"; exit 1; fi
echo "$n checks: all passed"
