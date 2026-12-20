-- Load only whitelisted scalar values. Never execute the preferences as Lua.
local choices = {
    dock = {"auto", "always"},
    motion = {"full", "reduced"},
    gestures = {"on", "off"},
    scroll = {"natural", "traditional"},
    windows = {"tiled", "floating"},
    terminal = {"Return", "T", "F2"},
    close = {"Q", "F4", "BackSpace"},
    search = {"space", "D", "F3"},
}
local values = {}
for key, allowed in pairs(choices) do values[key] = allowed[1] end

local config = os.getenv("XDG_CONFIG_HOME")
if not config or config:sub(1,1) ~= "/" then
    local home = os.getenv("HOME")
    if not home or home == "" then return values end
    config = home .. "/.config"
end
local file = io.open(config .. "/vesper/preferences.conf", "rb")
if not file then return values end
local content = file:read(65537)
file:close()
if not content or #content > 65536 then return values end
for line in (content .. "\n"):gmatch("([^\n]*)\n") do
    local key, value = line:match("^[%s]*([a-z]+)[%s]*=[%s]*([A-Za-z0-9]+)[%s]*$")
    if key and choices[key] then
        for _, allowed in ipairs(choices[key]) do
            if value == allowed then values[key] = value; break end
        end
    end
end
return values
