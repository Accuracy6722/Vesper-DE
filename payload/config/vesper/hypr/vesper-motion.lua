-- Vesper motion. Speed is in deciseconds (2.4 = 240 ms).
hl.curve("vesperIn",     { type = "bezier", points = {{0.20, 0.75}, {0.26, 1.00}} })
hl.curve("vesperOut",    { type = "bezier", points = {{0.38, 0.00}, {0.69, 0.46}} })
hl.curve("vesperTravel", { type = "bezier", points = {{0.25, 0.65}, {0.25, 1.00}} })

local function motion(leaf, speed, curve, style)
  hl.animation({ leaf = leaf, enabled = VesperPrefs.motion == "full", speed = speed, bezier = curve, style = style })
end
motion("windows",       2.45, "vesperTravel")
motion("windowsIn",     2.60, "vesperIn", "popin 94%")
motion("windowsOut",    1.65, "vesperOut", "popin 96%")
motion("windowsMove",   2.35, "vesperTravel")
motion("border",        1.80, "vesperIn")
motion("fade",          1.80, "vesperIn")
motion("fadeIn",        2.10, "vesperIn")
motion("fadeOut",       1.50, "vesperOut")
-- Menus animate their own content; compositor only eases their visibility.
motion("layers",        1.80, "vesperIn")
motion("layersIn",      1.65, "vesperIn", "fade")
motion("layersOut",     1.40, "vesperOut", "fade")
motion("fadeLayersIn",  1.65, "vesperIn")
motion("fadeLayersOut", 1.40, "vesperOut")
motion("workspaces",    2.65, "vesperTravel", "slidefade 14%")
motion("workspacesIn",  2.65, "vesperTravel", "slidefade 14%")
motion("workspacesOut", 2.65, "vesperTravel", "slidefade 14%")

-- Leave the existing three-finger horizontal workspace gesture intact.
local launchApps = [[
  case "$(vesper-ipc call glass status 2>/dev/null)" in
    *"; apps;"*) ;;
    *) vesper-ipc call glass launcher ;;
  esac
]]


-- Reverse the launcher gesture without dismissing unrelated overlays.
local closeApps = [[
  case "$(vesper-ipc call glass status 2>/dev/null)" in
    *"; apps;"*) vesper-ipc call glass close ;;
  esac
]]
if VesperPrefs.gestures == "on" then
  hl.gesture({ fingers = 3, direction = "up", action = function() hl.exec_cmd(launchApps) end })
  hl.gesture({ fingers = 3, direction = "down", action = function() hl.exec_cmd(closeApps) end })
end
