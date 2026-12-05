-- Keep only your personal keybinding overrides here. Add new bindings with
-- o.bind or replace defaults with o.rebind.

-- See current bindings and descriptions:
--   omarchy menu keybindings --print

-- To disable every Omarchy default binding, set this in
-- ~/.config/hypr/hyprland.lua before require("default.hypr.omarchy"), then add
-- only the bindings you want below:
--   omarchy_default_bindings = false

-- To disable all preinstalled app/webapp bindings, set:
--   omarchy_preinstalled_bindings = false

-- Add a new binding.
-- o.bind("SUPER + SHIFT + R", "SSH", "alacritty -e ssh your-server")

-- Change an existing binding. o.rebind takes the same arguments as o.bind.
-- This example replaces the default file manager with Flea.
-- o.rebind("SUPER + SHIFT + F", "File manager", { launch = "flea" })

-- Disable a default binding without replacing it.
-- hl.unbind("SUPER + SHIFT + B")

-- Logitech MX Keys examples:
-- o.bind("SUPER + H", nil, "voxtype record toggle")
-- o.bind("SUPER + PERIOD", nil, { panel = "omarchy.emojis" })

-- Synthetic test binds (tests/make_fixture.py): one of each kind the tests need that stock Omarchy lacks.
hl.define_submap("resize", function()
  hl.bind("ESCAPE", hl.dsp.submap("reset"))
end)
o.bind("code:66", "Escape (Caps tap)", function() end, { release = true, ignore_mods = true })
o.bind("SUPER + ALT + F12", "Notify (every submap)", "notify-send hello", { submap_universal = true })

-- Synthetic Mod3 binds (tests/make_fixture.py): a keyboard with a Mod3 modifier, on two of its layers.
o.bind("MOD3 + C", "Copy (Mod3 layer)", "wl-copy")
o.bind("MOD3 + SHIFT + V", "Paste (Mod3 Shift layer)", "wl-paste")
