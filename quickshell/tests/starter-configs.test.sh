#!/usr/bin/env bash
# Tests for starter-configs.sh: each case copies the files it reads into a
# temporary folder, plants one thing the starters must not have (or one
# harmless thing they may), and checks the test fails, or passes, as it
# should. Nothing outside the temporary folder is read or changed.
#
#     quickshell/tests/starter-configs.test.sh
#
# The text checks run with lua and niri hidden, so they behave the same
# everywhere. The evaluated cases run when lua is installed (in CI's Arch
# job), and are skipped otherwise.
set -u
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
W=$(mktemp -d)
trap 'rm -rf -- "$W"' EXIT
n=0 bad=0

# Only these tools, so the text cases never see lua or niri.
BASE=$W/base
mkdir "$BASE"
for c in bash env awk grep sed sort uniq cut paste tr wc head tail mktemp rm cat cp mkdir find cmp \
    sha256sum xargs comm diff ln touch realpath dirname chmod jq stat readlink mv; do
    p=
    for d in /usr/bin /bin; do [[ -x $d/$c ]] && { p=$d/$c; break; }; done
    [[ -n $p ]] || p=$(type -P "$c") || { echo "the tests need $c"; exit 2; }
    ln -s "$p" "$BASE/$c"
done
LUA=$(type -P lua || true)

# The files starter-configs.sh reads, as they are now.
TPL=$W/tpl
mkdir -p "$TPL/quickshell/tests"
cp -r "$ROOT/dotfiles-defaults" "$ROOT/hypr" "$ROOT/niri" "$TPL/"
cp -r "$ROOT/quickshell/scripts" "$TPL/quickshell/"
(cd "$ROOT" && find quickshell -path quickshell/packaging -prune -o -name '*.qml' -print0 | xargs -0 cp --parents -t "$TPL")
cp "$ROOT/quickshell/dependencies.txt" "$TPL/quickshell/"
cp -r "$ROOT/quickshell/references" "$ROOT/quickshell/defaults" "$ROOT/quickshell/panorama.json" "$TPL/quickshell/"
cp "$ROOT/quickshell/tests/starter-configs.sh" "$ROOT/quickshell/tests/hypr-starts.lua" "$TPL/quickshell/tests/"
T=$W/case
H=$T/dotfiles-defaults/hypr/hyprland.lua
N=$T/dotfiles-defaults/niri/config.kdl

fresh() { rm -rf "$T"; cp -a "$TPL" "$T"; }
hypr() { printf '%s\n' "$1" >>"$H"; }                       # at the end
niri() { printf '%s\n' "$1" >>"$N"; }                       # at the top level
niri_bind() { sed -i "/^binds {/a\\    $1" "$N"; }          # in binds { }
# allow HYPR|NIRI KEY: one more basic key, for cases about something else.
allow() { sed -i "s/^$1_KEYS=(/&$2 /" "$T/quickshell/tests/starter-configs.sh"; }
# replace_in FILE OLD NEW: OLD, exactly once, by NEW (no sed escaping).
replace_in() {
    local f=$1 old=$2 new=$3 text
    text=$(cat -- "$f"; echo x); text=${text%x}
    [[ $text == *"$old"* ]] || { echo "     (test setup: $old not in $f)"; bad=1; return 1; }
    printf '%s' "${text/"$old"/"$new"}" >"$f"
}

# expect NAME CODE PATTERN [lua|DIR]: the test exits CODE, with PATTERN in its
# output; with lua, lua is on its PATH too; with a folder, what's in that.
expect() {
    n=$((n + 1))
    local out code path=$BASE
    if [[ ${4-} == lua ]]; then
        [[ -n $LUA ]] || { echo "skip $1 (no lua)"; n=$((n - 1)); return; }
        mkdir -p "$W/lua-bin"
        ln -sf "$LUA" "$W/lua-bin/lua"
        path=$W/lua-bin:$BASE
    elif [[ -n ${4-} ]]; then
        path=$4:$BASE
    fi
    out=$(env -i PATH="$path" bash "$T/quickshell/tests/starter-configs.sh" 2>&1)
    code=$?
    if [[ $code == "$2" ]] && grep -qE -- "$3" <<<"$out"; then
        echo "ok   $1"
    else
        echo "FAIL $1 (exit $code, wanted $2 and /$3/)"
        grep -E '^(FAIL|couldn|     )' <<<"$out" | head -n 6 | sed 's/^/     | /'
        bad=1
    fi
}

echo "## As they are"
fresh; expect "the starters pass" 0 "all passed"
fresh; rm "$BASE/stat"; expect "a tool missing stops the test, never passes it" 2 "stat is not installed"; ln -s "$(type -P stat)" "$BASE/stat"

echo "## Hyprland"
fresh; hypr 'hl.env("LIBVA_DRIVER_NAME", "nvidia")'; expect "an NVIDIA variable" 1 "FAIL no graphics-vendor settings in hyprland.lua"
fresh; hypr 'hl.env("AQ_DRM_DEVICES", "/dev/dri/card1")'; expect "a GPU chosen by device" 1 "FAIL no graphics-vendor settings in hyprland.lua"
fresh; hypr 'hl.bind("ALT + V", hl.dsp.exec_cmd("prime-run kitty"))'; expect "prime-run" 1 "FAIL no graphics-vendor settings in hyprland.lua"
fresh; hypr 'hl.device({ name = "epic-mouse-v1", sensitivity = -0.5 })'; expect "a device block" 1 "FAIL no device or monitor settings in hyprland.lua"
fresh; hypr 'hl.monitor({ output = "DP-1", mode = "preferred", position = "auto", scale = 1 })'; expect "a monitor rule" 1 "FAIL no device or monitor settings in hyprland.lua"
fresh; sed -i 's/^\(        follow_mouse = 1,\)$/\1\n        left_handed  = true,/' "$H"; expect "left-handed input" 1 "FAIL no left-handed input in hyprland.lua"
fresh; sed -i 's/active_opacity     = 1.0/active_opacity     = 0.65/' "$H"; expect "translucent active windows" 1 "FAIL hyprland.lua: windows fully opaque"
fresh; sed -i 's/inactive_opacity   = 1.0/inactive_opacity   = 0.9/' "$H"; expect "translucent inactive windows" 1 "FAIL hyprland.lua: windows fully opaque"
fresh; sed -i '/inactive_opacity/d' "$H"; expect "inactive opacity left out" 1 "FAIL hyprland.lua: windows fully opaque"
fresh; hypr 'hl.window_rule({ name = "x", match = { class = ".*" }, opacity = "0.9 0.9" })'; expect "an opacity rule" 1 "FAIL hyprland.lua: windows fully opaque"
fresh; hypr 'hl.window_rule({ name = "slack", match = { class = "^(Slack)$" }, workspace = "2" })'; expect "a rule for an app" 1 "FAIL hyprland.lua: window rules only for all windows"
fresh; hypr 'hl.window_rule({ name = "pip", match = { title = "^Picture-in-Picture$" }, float = true })'; expect "a rule by title" 1 "FAIL hyprland.lua: window rules only for all windows"
fresh; sed -i 's|^\(    hl.exec_cmd(os.getenv("HOME").*\)$|\1\n    hl.exec_cmd("wl-paste --watch cliphist store")|' "$H"; expect "clipboard history at login" 1 "FAIL hyprland.lua starts no clipboard history"
fresh; sed -i 's|^\(    hl.exec_cmd(os.getenv("HOME").*\)$|\1\n    hl.exec_cmd("kitty")|' "$H"; expect "another program at login" 1 "FAIL hyprland.lua starts nothing at login but the shell"
fresh; hypr 'hl.bind(mainMod .. " + L", hl.dsp.exec_cmd("kitty"))'; expect "SUPER + L bound" 1 "FAIL hyprland: SUPER \+ L free"
fresh; hypr 'hl.bind("SUPER + L", hl.dsp.exec_cmd("kitty"))'; expect "SUPER + L bound, written out" 1 "FAIL hyprland: SUPER \+ L free"
fresh; hypr 'hl.bind("ALT + SUPER + L", hl.dsp.exec_cmd("kitty"))'; allow HYPR ALT+SUPER+L; expect "a different key with L is fine" 0 "all passed"
fresh; hypr 'hl.bind(mainMod .. " + Q", hl.dsp.exec_cmd("kitty"))'; expect "a key bound twice" 1 "FAIL hyprland: no key bound twice"
fresh; hypr 'hl.bind("super + r", hl.dsp.exec_cmd("kitty"))'; expect "the launcher's key bound again" 1 "FAIL hyprland: no key bound twice"
fresh; hypr 'hl.bind("ALT + D", hl.dsp.exec_cmd("discord"))'; expect "a personal app" 1 "runs discord, which isn't in this test's DEPS"
fresh; hypr 'hl.bind("ALT + D", hl.dsp.exec_cmd("~/.local/bin/goland"))'; expect "a program by path" 1 "runs a program by path"
fresh; hypr 'hl.bind("ALT + D", hl.dsp.exec_cmd("kitty -e $EDITOR"))'; allow HYPR ALT+D; expect "a program's arguments aren't programs" 0 "all passed"
fresh; hypr 'hl.bind("ALT + D", hl.dsp.exec_cmd("kitty; discord"))'; expect "a second program after ;" 1 "runs discord"
fresh; hypr 'hl.bind("ALT + D", hl.dsp.exec_cmd("kitty | discord"))'; expect "a second program after |" 1 "runs discord"
fresh; hypr 'hl.bind("ALT + D", hl.dsp.exec_cmd("kitty $(discord)"))'; expect "a program in \$( )" 1 "runs discord"
fresh; hypr 'local browser = "firefox"'; hypr 'hl.bind("ALT + D", hl.dsp.exec_cmd(browser))'; expect "a program in a local variable" 1 "runs firefox"
fresh; hypr 'hl.bind("ALT + D", hl.dsp.exec_cmd([[discord]]))'; expect "a command written as a long string" 1 "a command this test can't read"
fresh; hypr 'hl.bind("ALT + D", hl.dsp.exec_cmd("~/.config/quickshell/scripts/no-such-script"))'; expect "a shell script that doesn't exist" 1 "scripts/no-such-script, which isn't an executable script"
fresh; chmod -x "$T/quickshell/scripts/screenshot"; expect "a shell script that isn't executable" 1 "scripts/screenshot, which isn't an executable script"
fresh; sed -i 's/kitty, wpctl (wireplumber), brightnessctl,/kitty, wpctl (wireplumber),/' "$H"; expect "a program the comments don't name" 1 "runs brightnessctl, which the starter's comments don't mention"
fresh; sed -i 's/wpctl (wireplumber)/wpctl/' "$H"; expect "a package the comments don't name" 1 "needs wireplumber, which the starter's comments don't mention"
fresh; sed -i '/^pkg  base  playerctl /d' "$T/quickshell/dependencies.txt"; expect "a program install.sh doesn't install" 1 "needs playerctl, which install.sh doesn't install"
fresh; sed -i 's/^pkg  base  playerctl /pkg  extras  playerctl /' "$T/quickshell/dependencies.txt"; expect "one only --extras installs" 1 "needs playerctl, which install.sh doesn't install"
fresh; hypr 'hl.exec_cmd ("kitty")'; expect "a space before ( still starts something (review finding)" 1 "FAIL hyprland.lua starts nothing at login but the shell"
fresh; hypr 'hl.exec_cmd( "discord" )'; expect "spaces inside ( )" 1 "runs discord"
fresh; hypr 'hl . exec_cmd("discord")'; expect "spaces around the dot" 1 "runs discord"
fresh; hypr 'hl.bind("ALT + D", hl.dsp.exec_cmd ("discord"))'; expect "a space before ( in a key" 1 "runs discord"
fresh; hypr 'hl.bind("ALT + D", hl.dsp . exec_cmd("discord"))'; expect "spaces around a key's dot" 1 "runs discord"
fresh; hypr 'hl.exec_cmd"discord"'; expect "a call without brackets" 1 "a command this test can't read"
fresh; hypr 'hl.exec_cmd{ "discord" }'; expect "a call with a table" 1 "a command this test can't read"
fresh; hypr 'hl.exec_cmd('; hypr '    "discord")'; expect "a call over two lines" 1 "a command this test can't read"
fresh; hypr 'local run = hl.exec_cmd'; hypr 'run("discord")'; expect "exec_cmd kept in a variable" 1 "a command this test can't read"
fresh; hypr 'local h = hl'; hypr 'h.exec_cmd("discord")'; expect "hl under another name" 1 "exec_cmd used in a way this test can't read"
fresh; hypr 'hl["exec_cmd"]("discord")'; expect "exec_cmd by index" 1 "exec_cmd used in a way this test can't read"
fresh; hypr 'os.execute("discord &")'; expect "os.execute" 1 "FAIL Hyprland files start nothing through os.execute or io.popen"
fresh; hypr 'io . popen("discord")'; expect "io.popen" 1 "FAIL Hyprland files start nothing through os.execute or io.popen"
fresh; hypr 'local my_exec_cmd_note = 1'; expect "exec_cmd inside another name is fine" 0 "all passed"
fresh; hypr 'hl.bind("ALT + D", hl.dsp.exec_cmd("qs ipc call screenRecord nope"))'; expect "a qs ipc call to a function the shell lacks" 1 "the shell has no screenRecord.nope\(\)"
fresh; hypr 'hl.bind("ALT + D", hl.dsp.exec_cmd("qs ipc call noSuchPanel toggle"))'; expect "a qs ipc call to a handler the shell lacks" 1 "the shell has no noSuchPanel.toggle\(\)"
fresh; hypr '-- hl.env("LIBVA_DRIVER_NAME", "nvidia") and hl.bind(mainMod .. " + L", ...)'; expect "comments are only comments" 0 "all passed"
fresh; hypr '--[[ hl.device({ name = "x" })'; hypr 'hl.exec_cmd("wl-paste --watch cliphist store") ]]'; expect "long comments too" 0 "all passed"
fresh; hypr 'hl.bind("ALT + D", hl.dsp.exec_cmd("kitty --single-instance"))'; allow HYPR ALT+D; expect "-- inside a string isn't a comment" 0 "all passed"
fresh; hypr 'hl.bind("ALT + D", hl.dsp.exec_cmd("kitty --title \"x\""))'; expect "an escaped quote can't be read" 1 "a command this test can't read"

echo "## niri"
fresh; niri 'spawn-sh-at-startup "wl-paste --watch cliphist store"'; expect "clipboard history at login" 1 "FAIL config.kdl starts no clipboard history"
fresh; niri 'spawn-at-startup "kitty"'; expect "another program at login" 1 "FAIL config.kdl starts nothing at login but the shell"
fresh; niri_bind 'Mod+L { spawn "kitty"; }'; expect "Mod+L bound" 1 "FAIL niri: Mod\+L free"
fresh; niri_bind 'Super+L { spawn "kitty"; }'; expect "Super+L bound" 1 "FAIL niri: Mod\+L free"
fresh; niri_bind 'Mod+Q { spawn "kitty"; }'; expect "a key bound twice" 1 "FAIL niri: no key bound twice"
fresh; niri_bind 'Mod+R { spawn "kitty"; }'; expect "the launcher's key bound again" 1 "FAIL niri: no key bound twice"
fresh; niri_bind 'Mod+D { spawn "discord"; }'; expect "a personal app" 1 "runs discord, which isn't in this test's DEPS"
fresh; niri_bind 'Mod+D { spawn-sh "kitty && discord"; }'; expect "a second program in spawn-sh" 1 "runs discord"
fresh; niri_bind 'Mod+D { spawn r#"discord"#; }'; expect "a raw-string spawn" 1 "a spawn this test can't read"
fresh; niri 'output "eDP-1" { scale 1.5; }'; expect "an output block" 1 "FAIL no output or device settings in config.kdl"
fresh; niri '/-output "HDMI-A-1" {'; niri '    mode "1920x1080"'; niri '}'; expect "a commented-out output block is fine" 0 "all passed"
fresh; niri 'input { mouse { left-handed; } }'; expect "left-handed input" 1 "FAIL no left-handed input in config.kdl"
fresh; niri 'environment { __GL_VRR_ALLOWED "0"; }'; expect "an NVIDIA variable" 1 "FAIL no graphics-vendor settings in config.kdl"
fresh; niri 'window-rule { opacity 0.9; }'; expect "an opacity rule" 1 "FAIL config.kdl: no opacity settings"
fresh; niri 'window-rule { match app-id="slack"; open-on-workspace "2"; }'; expect "a rule for an app" 1 "FAIL config.kdl: window rules only for all windows"
fresh; niri '// spawn-at-startup "discord"'; niri '/* Mod+L { spawn "kitty"; } */'; expect "comments are only comments" 0 "all passed"
fresh; niri '/-spawn-at-startup "kitty"'; niri 'spawn-at-startup "discord"'; expect "a node after a one-line /- is live (review finding)" 1 "FAIL config.kdl starts nothing at login but the shell"
fresh; niri '/-spawn-at-startup "kitty"'; niri 'environment {'; niri '    __GL_VRR_ALLOWED "0"'; niri '}'; expect "a block after a one-line /- is live (review finding)" 1 "FAIL no graphics-vendor settings in config.kdl"
fresh; niri '/-environment {'; niri '    FOO "1"'; niri '}'; niri 'spawn-at-startup "discord"'; expect "a node after a /- block is live" 1 "FAIL config.kdl starts nothing at login but the shell"
fresh; niri '/-environment {'; niri '    __GL_VRR_ALLOWED "0"'; niri '}'; expect "what a /- block holds is commented out" 0 "all passed"
fresh; niri '/-spawn-at-startup "discord"; spawn-at-startup "kitty"'; expect "a node after a /- node and ; on one line is live" 1 "FAIL config.kdl starts nothing at login but the shell"
fresh; niri '/-'; niri 'spawn-at-startup "discord"'; expect "a /- alone on its line comments out the next node" 0 "all passed"
fresh; niri_bind 'Mod+D { /-spawn "kitty"; spawn "discord"; }'; expect "a child after a /- child is live" 1 "runs discord"
fresh; niri_bind 'Mod+D { spawn "kitty"; /-spawn "discord" }'; niri_bind 'Mod+L { spawn "kitty"; }'; expect "a /- child before a closing brace keeps the brace" 1 "FAIL niri: Mod\+L free"
fresh; niri_bind 'Mod+D /-{ spawn "discord"; }'; allow NIRI SUPER+D; expect "a /- children block is commented out" 0 "all passed"
fresh; niri 'spawn-at-startup "kitty" /-"discord"'; expect "a /- before an argument can't be read" 1 "FAIL niri files: every /- comment can be read"
fresh; niri_bind 'Mod+D /-repeat=false { spawn "kitty"; }'; expect "a /- before a property can't be read" 1 "FAIL niri files: every /- comment can be read"

echo "## Basic keys only"
fresh; hypr 'hl.bind("ALT + D", hl.dsp.exec_cmd("kitty"))'; expect "hyprland: another active key" 1 "not a basic key: ALT\+D"
fresh; niri_bind 'Mod+D { spawn "kitty"; }'; expect "niri: another active key" 1 "not a basic key: SUPER\+D"
fresh; sed -i '/^hl.bind("SHIFT + Print"/d' "$H"; expect "hyprland: a basic key missing" 1 "not bound: SHIFT\+PRINT"
fresh; sed -i '/^    Mod+Escape /d' "$N"; expect "niri: a basic key missing" 1 "not bound: SUPER\+ESCAPE"
fresh; sed -i 's/^-- \(hl.bind(mainMod .. " + P"\)/\1/' "$H"; expect "hyprland: an optional key on" 1 "not a basic key: SUPER\+P"
fresh; sed -i 's,^    // \(Mod+P \),    \1,' "$N"; expect "niri: an optional key on" 1 "not a basic key: SUPER\+P"
fresh; printf 'hl.bind("ALT + D", hl.dsp.window.close())\n' >>"$T/hypr/quickshell.lua"; expect "a key in the shell's own Hyprland file" 1 "FAIL hyprland: the shell's own file binds no key"
fresh; printf 'binds {\n    Mod+D { quit; }\n}\n' >>"$T/niri/quickshell.kdl"; expect "a key in the shell's own niri file" 1 "FAIL niri: the shell's own file binds no key"
fresh; printf 'recent-windows {\n    binds {\n    }\n}\n' >>"$T/niri/quickshell.kdl"; expect "niri's window switcher keys changed by it" 1 "FAIL niri: the shell's own file binds no key"
fresh; hypr '-- hl.bind("Print", hl.dsp.exec_cmd("kitty"))'; expect "hyprland: an optional key that's taken" 1 "FAIL hyprland: with every optional key on"
fresh; niri_bind '\/\/ Mod+Q { spawn "kitty"; }'; expect "niri: an optional key that's taken" 1 "FAIL niri: with every optional key on"
fresh; hypr '-- hl.bind("ALT + D", hl.dsp.exec_cmd("discord"))'; expect "an optional key running something not installed" 1 "optional keys on: 'discord' runs discord"

echo "## At runtime"
fresh; replace_in "$T/quickshell/services/Features.qml" 'property bool windowStyling: false' 'property bool windowStyling: true'; expect "window styling on by default" 1 "FAIL windowStyling is off by default"
fresh; sed -i 's/"switching": "hyprland"/"switching": "panorama"/' "$T/quickshell/panorama.json"; expect "the panorama taking the workspace keys as shipped" 1 "FAIL the panorama leaves Hyprland's workspace keys alone"
fresh; echo '{"windowStyling": true}' >"$T/quickshell/defaults/features.json"; expect "a features file shipped" 1 "FAIL no settings file is shipped"
fresh; printf '// ["hyprctl", "eval", "x"]\n' >>"$T/quickshell/services/Weather.qml"; expect "another service that changes Hyprland's config" 1 "     services/Weather.qml"

echo "## Reference files and IPC"
R=$T/quickshell/references
fresh; printf 'hl.bind("ALT + D", hl.dsp.exec_cmd("qs ipc call noSuchPanel toggle"))\n' >>"$R/hyprland.lua"; expect "a wrong command in the Hyprland reference" 1 "references/hyprland.lua: .*the shell has no noSuchPanel.toggle"
fresh; sed -i 's/ "changeVisible" "wifi"/ "changeVisible"/' "$R/niri.kdl"; expect "an argument left out" 1 "references/niri.kdl: .*networkPanel.changeVisible\(\) takes 1 arguments"
fresh; hypr '-- hl.bind("ALT + D", hl.dsp.exec_cmd("qs ipc call powerMenu toggle now"))'; expect "an argument too many, in an optional key" 1 "powerMenu.toggle\(\) takes 0 arguments"
fresh; sed -i 's/launcherWindow toggle`/launcherWindow open`/' "$R/README.md"; expect "a wrong command in the reference README" 1 "references/README.md: .*the shell has no launcherWindow.open"
fresh; printf 'hl.bind("SUPER + r", hl.dsp.window.close())\n' >>"$R/hyprland.lua"; expect "a key twice in a reference file" 1 "FAIL hyprland: no key bound twice in the reference file"
fresh; printf 'hl.exec_cmd("qs")\n' >>"$R/hyprland.lua"; expect "a reference file that starts something" 1 "FAIL the reference files start nothing at login"
fresh; replace_in "$T/quickshell/shell.qml" 'function cycleStyle(): void {' 'function cycleStyle() {'; expect "an IPC function without a return type" 1 "launcherWindow cycleStyle"

echo "## Hyprland's own check (a stand-in for it)"
if ((EUID == 0)); then
    echo "skip: Hyprland refuses root"
else
    mkdir "$W/hypr-bin"
    # As Hyprland does: render_power is 1 to 4; it needs XDG_RUNTIME_DIR; the
    # result is printed, and the exit status says it too.
    cat >"$W/hypr-bin/Hyprland" <<'EOF'
#!/usr/bin/env bash
[[ $1 == --verify-config && $2 == -c && -f $3 && -d $XDG_RUNTIME_DIR ]] || exit 1
[[ -f ${3%/*}/quickshell.lua && -f ${3%/*}/colors.lua ]] || exit 1
printf '\n\n======== Config parsing result:\n\n'
if grep -qE 'render_power *= *([05-9]|[1-9][0-9])' "$3"; then echo "render_power: out of range"; exit 1; fi
echo "config ok"
EOF
    chmod 755 "$W/hypr-bin/Hyprland"
    fresh; expect "the starter, with its optional keys, and the reference pass" 0 "ok   Hyprland --verify-config: the reference file" "$W/hypr-bin"
    fresh; sed -i 's/render_power = 4/render_power = 5/' "$H"; expect "a value out of range (DEF-004)" 1 "FAIL Hyprland --verify-config: the starter .*" "$W/hypr-bin"
fi

echo "## Evaluated (lua)"
fresh; hypr 'for _, k in ipairs({ "L" }) do hl.bind(mainMod .. " + " .. k, hl.dsp.exec_cmd("kitty")) end'
expect "SUPER + L bound in a loop: text misses it, the probe doesn't" 1 "FAIL hyprland: SUPER \+ L free for screen locking \(evaluated\)" lua
fresh; hypr 'for _, k in ipairs({ "Q" }) do hl.bind(mainMod .. " + " .. k, hl.dsp.exec_cmd("kitty")) end'
expect "a key bound twice in a loop" 1 "FAIL hyprland: no key bound twice \(evaluated" lua
fresh; hypr 'local function run(c) return hl.dsp.exec_cmd(c) end'; hypr 'hl.bind("ALT + D", run("discord"))'
expect "a command made by a helper: text can't read it, and the probe finds it" 1 "a command this test can't read" lua
fresh; hypr 'local function run(c) return hl.dsp.exec_cmd(c) end'; hypr 'hl.bind("ALT + D", run("discord"))'
expect "the probe flags it too" 1 "FAIL hyprland: every command bound was read and checked as text" lua
fresh; hypr 'hl.config({'; expect "a syntax error" 1 "FAIL the Hyprland config fails to run" lua
fresh; hypr 'hl[("exec_" .. "cmd")]("discord")'; expect "an autostart text can't see: the run does" 1 "FAIL hyprland: every command started, as it loads or in callbacks, was read and checked as text" lua
fresh; hypr 'hl.on("window.open", function(w) if w.class then hl[("exec_" .. "cmd")]("discord") end end)'
expect "one in a callback given a window" 1 "     hyprland.lua: discord" lua
fresh; hypr 'hl.on("hyprland.start", function() os["exe" .. "cute"]("discord &") end)'; expect "a command started another way, in a callback" 1 "started another way: discord" lua
fresh; hypr 'hl.on("hyprland.start", function() error("boom") end)'; expect "a callback that fails" 1 "a callback failed" lua
fresh; replace_in "$H" 'hl.exec_cmd(os.getenv("HOME") .. "/.config/quickshell/scripts/qs-nothp qs")' 'local _ = 1'; expect "a config that starts nothing" 1 "FAIL hyprland: the config starts nothing" lua

echo
if ((bad)); then echo "$n checks: some FAILED"; exit 1; fi
echo "$n checks: all passed"
