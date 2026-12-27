-- Quickshell integration, loaded from hyprland.lua via require("quickshell").
-- Holds only what goes with the starter hyprland.lua: scale, blur and
-- animations. No keys: those are in hyprland.lua. The installer adds this
-- file only together with that starter, never to a config of yours.

---------------
---- SCALE ----
---------------

-- Panels are sized for scale 1. This catch-all rule only applies to monitors
-- without a rule of their own.
hl.monitor({
    output   = "",
    mode     = "preferred",
    position = "auto",
    scale    = "1",
})


----------------------------
---- BLUR AND ANIMATIONS ----
----------------------------

hl.config({
    decoration = {
        blur = {
            enabled           = true,
            size              = 12,
            passes            = 4,
            ignore_opacity    = true,
            new_optimizations = true,
            vibrancy          = 0.4,
        },
    },

    animations = {
        enabled = true,
    },
})

hl.curve("easeOutQuint",   { type = "bezier", points = { {0.23, 1},    {0.32, 1} } })
hl.curve("easeInOutCubic", { type = "bezier", points = { {0.65, 0.05}, {0.36, 1} } })
hl.curve("linear",         { type = "bezier", points = { {0, 0},       {1, 1} } })
hl.curve("almostLinear",   { type = "bezier", points = { {0.5, 0.5},   {0.75, 1.0} } })
hl.curve("quick",          { type = "bezier", points = { {0.15, 0},    {0.1, 1} } })
hl.curve("bounceCurve",    { type = "bezier", points = { {0.6, 1.5},   {0.8, 1} } })

hl.animation({ leaf = "global",        enabled = true, speed = 10,   bezier = "default" })
hl.animation({ leaf = "border",        enabled = true, speed = 5.39, bezier = "easeOutQuint" })
hl.animation({ leaf = "windows",       enabled = true, speed = 4.79, bezier = "bounceCurve" })
hl.animation({ leaf = "windowsIn",     enabled = true, speed = 4.5,  bezier = "bounceCurve", style = "slide 10%" })
hl.animation({ leaf = "windowsOut",    enabled = true, speed = 4.5,  bezier = "linear",      style = "popin 87%" })
hl.animation({ leaf = "fadeIn",        enabled = true, speed = 1.73, bezier = "almostLinear" })
hl.animation({ leaf = "fadeOut",       enabled = true, speed = 1.46, bezier = "almostLinear" })
hl.animation({ leaf = "fade",          enabled = true, speed = 3.03, bezier = "quick" })
hl.animation({ leaf = "layers",        enabled = true, speed = 3.81, bezier = "easeOutQuint" })
hl.animation({ leaf = "layersIn",      enabled = true, speed = 4,    bezier = "easeOutQuint", style = "fade" })
hl.animation({ leaf = "layersOut",     enabled = true, speed = 1.5,  bezier = "linear",       style = "fade" })
hl.animation({ leaf = "fadeLayersIn",  enabled = true, speed = 1.79, bezier = "almostLinear" })
hl.animation({ leaf = "fadeLayersOut", enabled = true, speed = 1.39, bezier = "almostLinear" })
hl.animation({ leaf = "workspaces",    enabled = true, speed = 0.5,  bezier = "bounceCurve",  style = "slidefadevert" })
hl.animation({ leaf = "workspacesIn",  enabled = true, speed = 4.5,  bezier = "bounceCurve",  style = "slidefadevert" })
hl.animation({ leaf = "workspacesOut", enabled = true, speed = 4.5,  bezier = "bounceCurve",  style = "slidefadevert" })

-- The shell's panel surface grows from a pixel to the whole screen when a
-- panel opens (and shrinks back once it has closed), and its OSD gets a
-- surface each time it shows. Both animate themselves; Hyprland's layer
-- animation on top drew the panels growing out of the top-left corner.
-- The desktop widgets, cava and the workspace disc grow to full screen
-- while dragged and shrink back on release; animated, they slid in from
-- the corner after every drop. The edge line's surface does the same each
-- time it opens out or is picked up. The panorama's surface grows over
-- the screen for a workspace switch and shrinks back to a pixel after.
hl.layer_rule({
    name    = "quickshell-panels-no-anim",
    match   = { namespace = "^quickshell:(panels|osd|widget|cava|workspacedisc|edgeline|panorama)$" },
    no_anim = true,
})
