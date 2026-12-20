-- Tile by default. SUPER + V still toggles floating for the current window.
hl.config({
  general = { resize_on_border = true, extend_border_grab_area = 9 },
  input = { follow_mouse = 0, touchpad = { natural_scroll = VesperPrefs.scroll == "natural" } },
})
-- Wayland delivers the Tab and Alt release events in compositor order.
hl.bind("ALT + Tab", hl.dsp.global("vesper:switch_next"), {description = "Vesper: next window"})
hl.bind("ALT + SHIFT + Tab", hl.dsp.global("vesper:switch_previous"), {description = "Vesper: previous window"})
hl.bind("Alt_L", hl.dsp.global("vesper:switch_alt_left"), {ignore_mods = true, non_consuming = true})
hl.bind("Alt_R", hl.dsp.global("vesper:switch_alt_right"), {ignore_mods = true, non_consuming = true})
hl.layer_rule({name="vesper-window-switcher", match={namespace="vesper-switcher"}, blur=true, ignore_alpha=0.18})

-- Tap SUPER by itself; a modifier chord does not activate this release bind.
local vesper_apps = hl.dsp.exec_cmd("vesper-ipc call glass launcher")
hl.bind("Super_L", vesper_apps, { release = true })
hl.bind("Super_R", vesper_apps, { release = true })

if VesperPrefs.windows == "floating" then
  hl.window_rule({name="vesper-preference-floating", match={class=".*"}, float=true})
end
hl.window_rule({name="vesper-settings-window", match={initial_title="^Настройки Vesper$"}, float=true, center=true})
hl.window_rule({name="vesper-wallpaper-dialog", match={class="^vesper-wallpaper$"}, float=true, center=true})

-- Subtle Vesper translucency for Dolphin only.
dofile(VesperHyprConfig .. "vesper-dolphin.lua")
