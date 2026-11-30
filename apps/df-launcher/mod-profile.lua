-- Apply the launcher profile to new-world setup in this process only.
local path = os.getenv('DF_LAUNCHER_MOD_PROFILE')
if not path or dfhack.df_launcher_mod_profile then return end
dfhack.df_launcher_mod_profile = true

local profile = require('json').decode_file(path)
local requested = profile.mods or profile
local gui = require('gui')

local function report(message)
    local log = io.open(path:gsub('mods%.json$', 'mods-load.txt'), 'a')
    if log then
        log:write(message, '\n')
        log:close()
    end
    dfhack.println(message)
end

local function apply(screen)
    local manager = reqscript('gui/mod-manager')
    local base = manager.get_modlist_fields('base_available', screen)
    local active = manager.get_modlist_fields('object_load_order', screen)
    local available = manager.get_modlist_fields('available', screen)
    local best, stock, preferred, enabled = {}, {}, {}, {}
    for i, entry in ipairs(base.id) do
        local id = entry.value
        if not best[id] or base.numeric_version[i] > base.numeric_version[best[id]] then best[id] = i end
        if base.src_dir[i]:match('^data/vanilla/') then stock[id] = true end
    end
    local function enable(id)
        if enabled[id] then return end
        assert(best[id], 'mod is unavailable to Dwarf Fortress: ' .. id)
        enabled[id] = true
        preferred[#preferred + 1] = id
    end
    for _, entry in ipairs(active.id) do
        if stock[entry.value] then enable(entry.value) end
    end
    for _, id in ipairs(requested) do
        -- DF can rewrite an info.txt ID that contains filename characters.
        -- Match the original metadata to the loaded entry instead of guessing
        -- DF's sanitization rules or changing the launcher's saved selection.
        local loaded_id = id
        if not best[id] then
            local metadata = require('script-manager').get_mod_info_metadata
            for i, entry in ipairs(base.id) do
                local dir = base.src_dir[i]
                local info = metadata(dir, 'ID')
                    or metadata(dfhack.filesystem.getBaseDir() .. dir, 'ID')
                if info and info.ID == id then
                    assert(loaded_id == id or loaded_id == entry.value,
                        'ambiguous loaded mod ID: ' .. id)
                    loaded_id = entry.value
                end
            end
        end
        enable(loaded_id)
    end

    -- The game has already resolved numeric versions and parsed the mod metadata.
    local requires = {}
    -- ipairs includes dependencies appended during this traversal.
    for _, id in ipairs(preferred) do
        local header = base.mod_header[best[id]]
        requires[id] = {}
        for i, entry in ipairs(header.dependencies) do
            local dependency = entry.value
            assert(best[dependency], id .. ' requires missing mod ' .. dependency)
            enable(dependency)
            requires[id][#requires[id] + 1] = {
                id = dependency, order = header.dependency_type[i],
            }
        end
    end

    local changes = {}
    for _, id in ipairs(preferred) do
        if not stock[id] then
            for _, entry in ipairs(base.mod_header[best[id]].conflicts) do
                local other = entry.value
                if enabled[other] then
                    assert(stock[other], id .. ' conflicts with ' .. other)
                    enabled[other] = nil
                    changes[#changes + 1] = id .. ' replaces ' .. other
                end
            end
        end
    end

    local before = {}
    for _, id in ipairs(preferred) do before[id] = {} end
    for _, id in ipairs(preferred) do
        if enabled[id] then
            for _, entry in ipairs(base.mod_header[best[id]].conflicts) do
                assert(not enabled[entry.value], id .. ' conflicts with ' .. entry.value)
            end
            for _, rule in ipairs(requires[id]) do
                assert(enabled[rule.id], id .. ' requires disabled mod ' .. rule.id)
                if rule.order.id_must_be_before then table.insert(before[id], rule.id) end
                if rule.order.id_must_be_after then table.insert(before[rule.id], id) end
            end
        end
    end

    local selected, visited, visiting = {}, {}, {}
    local function append(id)
        if visited[id] then return end
        assert(not visiting[id], 'cyclic mod load-order requirements involving ' .. id)
        visiting[id] = true
        for _, dependency in ipairs(before[id]) do append(dependency) end
        visiting[id], visited[id] = nil, true
        selected[#selected + 1] = best[id]
    end
    for _, id in ipairs(preferred) do
        if enabled[id] then append(id) end
    end

    local unused = {}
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
    for _, change in ipairs(changes) do report(change) end
    local order = {}
    for _, i in ipairs(selected) do order[#order + 1] = base.id[i].value end
    report('World mod load order: ' .. table.concat(order, ', '))
end

local function find_label(label)
    local width, height = dfhack.screen.getWindowSize()
    for y = 0, height - 1 do
        local row = {}
        for x = 0, width - 1 do
            local tile = dfhack.screen.readTile(x, y)
            local ch = tile and tonumber(tile.ch)
            row[x + 1] = ch and ch >= 32 and ch <= 126 and string.char(ch) or ' '
        end
        local x = table.concat(row):find(label, 1, true)
        if x then return x - 1, y end
    end
end

local function click(screen, label)
    local x, y = find_label(label)
    if not x then return false end
    local gps = df.global.gps
    local old_x, old_y = gps.mouse_x, gps.mouse_y
    gps.mouse_x, gps.mouse_y = x, y
    gui.simulateInput(screen, '_MOUSE_L')
    gps.mouse_x, gps.mouse_y = old_x, old_y
    return true
end

local previous, ready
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
        ready = ok and screen or false
        if not ok then report('Could not apply launcher mods: ' .. tostring(err)) end
    end)
end

if not profile.world then return end

local limits = {
    simple_world_size = 4, simple_history = 4, simple_civ_num = 4, simple_site_cap = 4,
    simple_beast = 4, simple_savagery = 4, simple_real_world_extinct = 4, simple_minerals = 4,
}

local function generate(remaining)
    if ready == false then return end
    local screen = dfhack.gui.getCurViewscreen(true)
    if df.viewscreen_titlest:is_instance(screen) and screen.mode == df.title_mode_type.MAIN_MENU then
        click(screen, 'Create new world')
    elseif screen == ready and df.viewscreen_new_regionst:is_instance(screen) then
        if find_label('Welcome to Dwarf Fortress') then
            click(screen, 'Okay')
        elseif find_label('World map size') then
            for key, max in pairs(limits) do
                local value = profile.world[key]
                assert(math.type(value) == 'integer' and value >= 0 and value <= max, 'invalid world setting: ' .. key)
                screen[key] = value
            end
            if click(screen, 'Create world') then
                report('Submitted basic world generation settings to Dwarf Fortress.')
                return
            end
        end
    end
    if remaining == 0 then
        report('Could not start world generation from the current Dwarf Fortress screen.')
        return
    end
    dfhack.timeout(10, 'frames', function() generate(remaining - 1) end)
end
dfhack.timeout(10, 'frames', function() generate(180) end)
