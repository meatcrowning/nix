-- Apply the launcher profile to new-world setup in this process only.
local path = os.getenv('DF_LAUNCHER_MOD_PROFILE')
if not path or dfhack.df_launcher_mod_profile then return end
dfhack.df_launcher_mod_profile = true

local function apply(screen)
    local manager = reqscript('gui/mod-manager')
    local base = manager.get_modlist_fields('base_available', screen)
    local active = manager.get_modlist_fields('object_load_order', screen)
    local available = manager.get_modlist_fields('available', screen)
    local profile = require('json').decode_file(path)
    local selected, unused, enabled = {}, {}, {}
    local function use(index)
        local id = base.id[index].value
        if enabled[id] then return end
        enabled[id] = true
        selected[#selected + 1] = index
    end
    -- Keep DF's stock packages in the order supplied by the game.
    for _, id in ipairs(active.id) do
        for i, candidate in ipairs(base.id) do
            if candidate.value == id.value and base.src_dir[i]:match('^data/vanilla/') then
                use(i)
                break
            end
        end
    end
    for _, id in ipairs(profile) do
        local best
        for i, candidate in ipairs(base.id) do
            if candidate.value == id and (not best or base.numeric_version[i] > base.numeric_version[best]) then
                best = i
            end
        end
        assert(best, 'mod is unavailable to Dwarf Fortress: ' .. id)
        use(best)
    end
    for i, id in ipairs(base.id) do
        if not enabled[id.value] then unused[#unused + 1] = i end
    end
    local function replace(fields, indices)
        for key, vector in pairs(fields) do
            for i = #vector - 1, 0, -1 do vector:erase(i) end
            for _, i in ipairs(indices) do
                local value = base[key][i]
                vector:insert('#', type(value) == 'userdata' and value:new() or value)
            end
        end
    end
    replace(active, selected)
    replace(available, unused)
end

local previous
dfhack.onStateChange.df_launcher_mod_profile = function(code)
    if code ~= SC_VIEWSCREEN_CHANGED then return end
    local screen = dfhack.gui.getViewscreenByType(df.viewscreen_new_regionst, 0)
    if not screen or screen == previous then
        previous = screen
        return
    end
    previous = screen
    dfhack.timeout(1, 'frames', function()
        if dfhack.gui.getViewscreenByType(df.viewscreen_new_regionst, 0) ~= screen then return end
        local ok, err = pcall(apply, screen)
        local message = ok and 'Applied launcher mods to new-world setup.' or ('Could not apply launcher mods: ' .. tostring(err))
        local log = io.open(path:gsub('mods%.json$', 'mods-load.txt'), 'a')
        if log then
            log:write(message, '\n')
            log:close()
        end
        dfhack.println(message)
    end)
end
