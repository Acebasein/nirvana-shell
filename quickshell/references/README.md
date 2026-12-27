# Optional settings to copy from

Nothing loads these files. Copy what you want into your own configs, and edit it there: the files here change with the shell's versions.

| File | For |
|---|---|
| [`hyprland.lua`](hyprland.lua) | Keys for `~/.config/hypr/hyprland.lua`, and one recommended layer rule |
| [`niri.kdl`](niri.kdl) | Keys for `~/.config/niri/config.kdl` |
| [`matugen.toml`](matugen.toml) | Having other apps follow the wallpaper's colours |

The installer adds a starter config only for a compositor whose config folder is missing or empty. It never changes, replaces or adds to a config of yours. If the installer made your config, the optional keys are in it already, commented out.

## Adding keys to your own config

1. Check that the key is free in your config. niri refuses a key bound twice in the same file; Hyprland runs both.
2. Copy the line. For Hyprland, copy `local mainMod = "SUPER"` too if your config has no `mainMod`.
3. Check the config: `Hyprland --verify-config` or `niri validate`.
4. To update the keys shown in the notes drawer, run `~/.config/quickshell/scripts/gen-ipc-commands.py`.

On Hyprland, the shell's keybinds manager can add keys too (`qs ipc call keybinds toggle`). It changes your config only when you save, shows which file, and keeps a backup.

## Without any keys

| To open | Click |
|---|---|
| Launcher | Its button on the bar |
| Settings | The gear on the bar |
| Power menu | The power button on the bar |
| Wallpaper picker | The edge line, then its System tab, then *Wallpaper* |

## Commands

Each works from a key, a script or a terminal while the shell is running. `qs ipc show` lists them all.

| Command | What it does |
|---|---|
| `qs ipc call launcherWindow toggle` | Launcher |
| `qs ipc call customizer toggle` | Settings |
| `qs ipc call wallpaper toggle` | Wallpaper picker |
| `qs ipc call powerMenu toggle` | Power menu |
| `qs ipc call controlCenter changeVisible` | Control centre |
| `qs ipc call networkPanel changeVisible wifi` | Network panel (or `bluetooth`; one of them is required) |
| `qs ipc call notepad toggle` | Notepad |
| `qs ipc call edgeLine toggle` | Edge line |
| `qs ipc call edgeLine minimal` | Minimal mode |
| `qs ipc call expose toggle` | Window overview (on niri, niri's own) |
| `qs ipc call widgets toggle` | Desktop widgets |
| `qs ipc call lockscreen toggle` | Lock screen themes |
| `qs ipc call avatarPicker toggle` | Avatars |
| `qs ipc call cavaWidget edit` | Move the audio visualizer |
| `qs ipc call pet toggle` | Pet hub |
| `qs ipc call keybinds toggle` | Keybinds manager |
| `qs ipc call screenRecord toggle` | Start or stop recording |
| `quickshell -p ~/.config/quickshell/Lock.qml` | Lock the screen |
