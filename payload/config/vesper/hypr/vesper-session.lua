hl.env("QT_QPA_PLATFORMTHEME", "qt6ct")
-- Vesper: session start and low-cost compositor effects.
local accent_path = (os.getenv("XDG_CONFIG_HOME") or os.getenv("HOME") .. "/.config") .. "/quickshell/vesper/accent-color"
local accent_file = io.open(accent_path, "r")
local saved_accent = accent_file and accent_file:read("*l") or ""
if accent_file then accent_file:close() end
local valid_accent = saved_accent:match("^%x%x%x%x%x%x$")
local active_high = valid_accent and "rgba(" .. saved_accent .. "62)" or "rgba(b0b0b070)"
local active_low = valid_accent and "rgba(" .. saved_accent .. "37)" or "rgba(92929260)"

hl.on("hyprland.start", function ()
    hl.exec_cmd("vesper-start")
end)
hl.config({
    general = {
        gaps_in = 5, gaps_out = 9, border_size = 1,
        col = {
            active_border = { colors = {active_high, active_low}, angle = 45 },
            inactive_border = "rgba(4e4e4e63)",
        },
    },
    decoration = {
        rounding = 14, rounding_power = 3,
        blur = { enabled = true, size = 5, passes = 1, vibrancy = 0.08 },
        shadow = { enabled = true, range = 12, render_power = 3, color = 0x82000000 },
    },
})
hl.layer_rule({ name = "vesper-clear", match = { namespace = "vesper-(dock|overlay|glass|menu|notify|search)" }, blur = true, ignore_alpha = 0.18 })

hl.bind("SUPER + " .. VesperPrefs.search, hl.dsp.exec_cmd("vesper-ipc call glass launcher"), {description="Vesper: search"})
hl.bind("SUPER + I", hl.dsp.exec_cmd("vesper-ipc call glass control"))

hl.layer_rule({ name = "vesper-clear-menu", match = { namespace = "vesper-bar" }, blur = false })

hl.bind("SUPER + ALT + D", hl.dsp.exec_cmd("vesper-ipc call glass pin"))
hl.bind("SUPER + ALT + W", hl.dsp.exec_cmd("vesper-ipc call glass wallpaper"))
-- Stock Hyprland blur is used without a plugin.

-- Physical slash (XKB code 61) works with both Latin and Russian layouts.
hl.bind("SUPER + code:61", hl.dsp.exec_cmd("vesper-ipc call glass shortcuts"))
