--@ module = true
-- Owned by Dwarf Fortress Launcher; installed over DwarfTalk's release gate.
-- DwarfTalk admits only Windows, but its Windows helper DLL is optional:
-- without it, history saves run synchronously and JSON uses the Lua codec.
-- Load the mod's own policy and present Linux builds of the same tested
-- DF/DFHack pair as the platform it checks for.
local own = debug.getinfo(1, 'S').source:gsub('^@', ''):gsub('\\', '/')
local original
for _, dir in ipairs(dfhack.internal.getScriptPaths()) do
    local path = (dir .. '/internal/dwarf-talk/compatibility.lua'):gsub('\\', '/')
    if path ~= own and not dir:find('dfhack%-config/scripts/?$')
            and dfhack.filesystem.isfile(path) then
        original = path
        break
    end
end
assert(original, 'DwarfTalk is not installed')

local env = setmetatable({}, {__index = _G})
local C = assert(loadfile(original, 't', env))()
local evaluate = C.evaluate

function C.evaluate(info)
    if type(info) ~= 'table' or type(info.platform) ~= 'string'
            or info.platform:lower() ~= 'linux' then
        return evaluate(info)
    end
    local translated = {}
    for key, value in pairs(info) do translated[key] = value end
    translated.platform = 'windows'
    if type(translated.df_version) == 'string' then
        translated.df_version = (translated.df_version:gsub(
            '^(v0%.%d+%.%d+) linux64 (STEAM)$', '%1 win64 %2'))
    end
    local result = evaluate(translated)
    result.detected_versions.platform = 'linux'
    if result.supported then
        result.message = 'DwarfTalk Beta: Linux shim active; native helper absent, Lua fallbacks in use.'
    end
    return result
end

compatibility = C
return C
