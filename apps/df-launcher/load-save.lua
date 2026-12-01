-- Owned by Dwarf Fortress Launcher. The selection belongs to this game process.
local save = os.getenv('DF_LAUNCHER_SAVE')
if not save or save == '' or dfhack.df_launcher_save_started then return end
dfhack.df_launcher_save_started = true

local gui = require('gui')
local mode = df.title_mode_type
local function folder(path)
    return path and path:match('([^/]+)/?$')
end

local function report(message)
    local log = os.getenv('DF_LAUNCHER_SAVE_LOG')
    local file = log and io.open(log, 'a')
    if file then
        file:write(message, '\n')
        file:close()
    end
    dfhack.println(message)
end

-- The current title screen draws its save lists directly and handles mouse
-- clicks itself. Clicking a rendered row uses the game's normal load path.
local function click_row(title, label, index)
    index = index or 0
    if index < 0 then return false end
    local width, height = dfhack.screen.getWindowSize()
    for y = 0, height - 1 do
        local row = {}
        for x = 0, width - 1 do
            local tile = dfhack.screen.readTile(x, y)
            local ch = tile and tonumber(tile.ch)
            row[x + 1] = ch and ch >= 32 and ch <= 126 and string.char(ch) or ' '
        end
        local x = table.concat(row):find(label, 1, true)
        if x and index > 0 then
            index = index - 1
        elseif x then
            local gps = df.global.gps
            local old_x, old_y = gps.mouse_x, gps.mouse_y
            gps.mouse_x, gps.mouse_y = x - 1, y
            gui.simulateInput(title, '_MOUSE_L')
            gps.mouse_x, gps.mouse_y = old_x, old_y
            return true
        end
    end
end

-- Save cards print their folder name. Prefer the card whose visible name is
-- the requested folder: list indices and scroll clamping have drifted from
-- the rendered order, opening a sibling such as NAME-from-HOST instead.
local function click_folder(title, index)
    local label = 'Folder: '
    local width, height = dfhack.screen.getWindowSize()
    local known = {}
    for _, entry in ipairs(title.savegame_header_game) do
        known[folder(entry.full_path) or ''] = true
    end
    local exact, prefixes = nil, {}
    for y = 0, height - 1 do
        local row = {}
        for x = 0, width - 1 do
            local tile = dfhack.screen.readTile(x, y)
            local ch = tile and tonumber(tile.ch)
            row[x + 1] = ch and ch >= 32 and ch <= 126 and string.char(ch) or ' '
        end
        row = table.concat(row)
        local start = 1
        while true do
            local x = row:find(label, start, true)
            if not x then break end
            local name = row:sub(x + #label):match('^(.-)%s%s') or row:sub(x + #label)
            name = name:gsub('%s+$', '')
            local shown = name:gsub('%.%.%.$', '')
            if name == save then
                exact = exact or {x = x, y = y}
            -- A shown name that is another save's folder is that save, not
            -- a truncated form of the requested one.
            elseif shown ~= '' and not known[shown] and save:sub(1, #shown) == shown then
                prefixes[#prefixes + 1] = {x = x, y = y, length = #shown}
            end
            start = x + #label
        end
    end
    local hit = exact
    if not hit and #prefixes == 1 then hit = prefixes[1] end
    if not hit then return click_row(title, label, index) end
    local gps = df.global.gps
    local old_x, old_y = gps.mouse_x, gps.mouse_y
    gps.mouse_x, gps.mouse_y = hit.x - 1, hit.y
    gui.simulateInput(title, '_MOUSE_L')
    gps.mouse_x, gps.mouse_y = old_x, old_y
    return true
end

local target, world_index, save_index, loaded
local function advance()
    local loading = dfhack.gui.getViewscreenByType(df.viewscreen_loadgamest, 0)
    if loading then
        report('Dwarf Fortress is loading ' .. save)
        return true
    end
    local title = dfhack.gui.getCurViewscreen(true)
    if not df.viewscreen_titlest:is_instance(title) then return end
    if title.mode == mode.MAIN_MENU then
        for _, entry in ipairs(title.savegame_header) do
            if folder(entry.full_path) == save then
                target = entry
                break
            end
        end
        assert(target, 'save folder is missing from the game menu')
        click_row(title, 'Continue active game')
    elseif title.mode == mode.CONTINUE_ACTIVE_WORLD then
        if not world_index then
            local world = target.world_header
            for i, entry in ipairs(title.savegame_header_world) do
                local header = entry.world_header
                -- Forked timelines retain the original world's IDs.
                if header.id1 == world.id1 and header.id2 == world.id2
                    and header.timeline_name == world.timeline_name then
                    world_index = i
                    break
                end
            end
            assert(world_index, 'world is missing from the game menu')
            title.scroll_position_world_choice = world_index
        else
            -- The game clamps the scroll offset near the end of the list.
            -- Select the target's visible card, rather than the first card.
            click_row(title, 'World: ', world_index - title.scroll_position_world_choice)
        end
    elseif title.mode == mode.CONTINUE_ACTIVE then
        if not save_index then
            for i, entry in ipairs(title.savegame_header_game) do
                if folder(entry.full_path) == save then
                    save_index = i
                    break
                end
            end
            assert(save_index, 'save is missing from its world menu')
            title.scroll_position_game_choice = save_index
        else
            click_folder(title, save_index - title.scroll_position_game_choice)
        end
    end
end

local function poll(tries)
    if loaded then return end
    local ok, done = pcall(advance)
    if not ok or (not done and tries == 0) then
        dfhack.onStateChange.df_launcher_load_save = nil
        report(('Could not automatically load %s: %s'):format(save, ok and 'the game menu did not respond' or done))
    elseif not done then
        dfhack.timeout(5, 'frames', function() poll(tries - 1) end)
    end
end

dfhack.onStateChange.df_launcher_load_save = function(code)
    if code == SC_WORLD_LOADED then
        dfhack.onStateChange.df_launcher_load_save = nil
        loaded = true
        local actual = folder(dfhack.getSavePath())
        report(actual == save and ('Loaded save ' .. save) or ('Game opened save ' .. tostring(actual) .. ' instead of ' .. save))
    end
end
dfhack.timeout(5, 'frames', function() poll(120) end)
