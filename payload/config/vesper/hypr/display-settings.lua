-- Load after normal monitor rules. The files are data, never executed as Lua.
local home = os.getenv("HOME")
local config = os.getenv("XDG_CONFIG_HOME") or (home .. "/.config")
local runtime = os.getenv("XDG_RUNTIME_DIR")
local signature = os.getenv("HYPRLAND_INSTANCE_SIGNATURE") or ""
local scales = {["1"]=1,["1.25"]=1.25,["1.5"]=1.5,["1.75"]=1.75,["2"]=2,["2.5"]=2.5,["3"]=3}
local rules = {}
local file
if runtime and signature:match("^[%w_.-]+$") then
    file = io.open(runtime .. "/vesper-displays/" .. signature .. "/preview.tsv", "r")
    if file then
        local deadline = tonumber(file:read("*l") or "0") or 0
        if deadline <= os.time() then file:close(); file = nil end
    end
end
if not file then file = io.open(config .. "/vesper/displays.tsv", "r") end
if file then
    for line in file:lines() do
        local name, mode, x, y, value, transform = line:match("^([%w_.-]+)\t(%d+x%d+@[%d.]+)\t(-?%d+)\t(-?%d+)\t([%d.]+)\t([0-7])$")
        if name and scales[value] then
            rules[name] = {output=name, mode=mode, position=x .. "x" .. y, scale=scales[value], transform=tonumber(transform)}
        end
    end
    file:close()
end
for _, rule in pairs(rules) do hl.monitor(rule) end
