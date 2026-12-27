-- Optional Hyprland keys and settings for Nirvana Shell. Nothing loads this
-- file: copy what you want into your own ~/.config/hypr/hyprland.lua. Check
-- first that a key isn't bound there already: Hyprland runs both. Then:
--     Hyprland --verify-config
--
-- Don't edit or require it from here: it changes with the shell's versions.

local mainMod = "SUPER"

-- Starts the shell with Hyprland:
-- hl.on("hyprland.start", function() hl.exec_cmd("qs") end)

-- Recommended: the shell's panels animate themselves. With Hyprland's layer
-- animations on top, they seem to grow out of the top-left corner.
hl.layer_rule({
    name    = "quickshell-panels-no-anim",
    match   = { namespace = "^quickshell:(panels|osd|widget|cava|workspacedisc|edgeline|panorama)$" },
    no_anim = true,
})

-- The launcher
hl.bind(mainMod .. " + R", hl.dsp.exec_cmd("qs ipc call launcherWindow toggle"))

-- The shell's panels
hl.bind(mainMod .. " + P",             hl.dsp.exec_cmd("qs ipc call powerMenu toggle"))
hl.bind(mainMod .. " + I",             hl.dsp.exec_cmd("qs ipc call customizer toggle"))
hl.bind(mainMod .. " + W",             hl.dsp.exec_cmd("qs ipc call wallpaper toggle"))
hl.bind(mainMod .. " + N",             hl.dsp.exec_cmd("qs ipc call notepad toggle"))
hl.bind(mainMod .. " + A",             hl.dsp.exec_cmd("qs ipc call avatarPicker toggle"))
hl.bind(mainMod .. " + T",             hl.dsp.exec_cmd("qs ipc call cavaWidget edit"))
hl.bind(mainMod .. " + space",         hl.dsp.exec_cmd("qs ipc call pet toggle"))
hl.bind(mainMod .. " + grave",         hl.dsp.exec_cmd("qs ipc call edgeLine toggle"))
hl.bind(mainMod .. " + SHIFT + grave", hl.dsp.exec_cmd("qs ipc call edgeLine minimal"))
hl.bind("ALT + TAB",                   hl.dsp.exec_cmd("qs ipc call expose toggle"))
hl.bind("ALT + SHIFT + N",             hl.dsp.exec_cmd("qs ipc call networkPanel changeVisible wifi"))
hl.bind("ALT + SHIFT + C",             hl.dsp.exec_cmd("qs ipc call controlCenter changeVisible"))
hl.bind("ALT + SHIFT + W",             hl.dsp.exec_cmd("qs ipc call widgets toggle"))

-- Lock the screen now, and the lock screen's themes
hl.bind("ALT + H",         hl.dsp.exec_cmd("quickshell -p ~/.config/quickshell/Lock.qml"))
hl.bind("ALT + SHIFT + H", hl.dsp.exec_cmd("qs ipc call lockscreen toggle"))

-- Screen recording: the focused monitor, to ~/Videos/recordings
hl.bind("ALT + R",         hl.dsp.exec_cmd("qs ipc call screenRecord toggle"))
hl.bind("ALT + SHIFT + R", hl.dsp.exec_cmd("qs ipc call screenRecord stop"))

-- Screenshots: the screen, an area, an area to the clipboard only
hl.bind("Print",         hl.dsp.exec_cmd("~/.config/quickshell/scripts/screenshot save output"))
hl.bind("SHIFT + Print", hl.dsp.exec_cmd("~/.config/quickshell/scripts/screenshot save area"))
hl.bind("CTRL + Print",  hl.dsp.exec_cmd("~/.config/quickshell/scripts/screenshot copy area"))
