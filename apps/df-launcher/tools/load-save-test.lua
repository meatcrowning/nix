-- Mock forked timelines, clamped title cards, and a save list whose rendered
-- order differs from its index order (a NAME-from-HOST sibling first).
local script = arg[1] or 'apps/df-launcher/load-save.lua'
local environment = {DF_LAUNCHER_SAVE = 'wanted'}
os.getenv = function(key) return environment[key] end
local queue, messages = {}, {}
local mode = {MAIN_MENU = 0, CONTINUE_ACTIVE_WORLD = 1, CONTINUE_ACTIVE = 2}
local other = {full_path = '/saves/other', world_header = {id1 = 2, id2 = 2, timeline_name = ''}}
local target = {full_path = '/saves/wanted', world_header = {id1 = 2, id2 = 2, timeline_name = 'fork'}}
local title = {mode = 0, savegame_header = {other, target},
    savegame_header_world = {other, other, target},
    savegame_header_game = {other, {full_path = '/saves/wanted-from-top-1'}, {full_path = '/saves/wanted'}}}
local gps = {mouse_x = 77, mouse_y = 88}
local rows
local loading = false
package.preload.gui = function() return {simulateInput = function(_, key)
    assert(key == '_MOUSE_L')
    if title.mode == 0 then
        title.mode = 1
    elseif title.mode == 1 then
        assert(gps.mouse_y == 3, 'clicked the wrong world card')
        title.mode = 2
    else
        assert(gps.mouse_y == 1, 'clicked the wrong save card')
        loading = true
    end
end} end
df = {title_mode_type = mode, global = {gps = gps}, viewscreen_loadgamest = {},
    viewscreen_titlest = {is_instance = function(_, screen) return screen == title end}}
dfhack = {
    onStateChange = {}, println = function(message) messages[#messages + 1] = message end,
    timeout = function(_, _, fn) queue[#queue + 1] = fn end,
    gui = {getCurViewscreen = function() return title end,
        getViewscreenByType = function() return loading and {} or nil end},
    screen = {getWindowSize = function() return 40, 5 end,
        readTile = function(x, y) return {ch = (rows[y] or ''):byte(x + 1) or 32} end},
}
dofile(script)
for _ = 1, 12 do
    rows = title.mode == 0 and {[0] = 'Continue active game'}
        or title.mode == 1 and {[1] = 'World: Other', [3] = 'World: Wanted'}
        or {[1] = 'Folder: wanted', [3] = 'Folder: wanted-from-top-1'}
    -- Simulate the game's render-time clamp after the script sets the offset.
    if title.scroll_position_world_choice then title.scroll_position_world_choice = 2 end
    if title.scroll_position_game_choice then title.scroll_position_game_choice = 2 end
    local fn = table.remove(queue, 1)
    if not fn then break end
    fn()
    assert(gps.mouse_x == 77 and gps.mouse_y == 88, 'mouse state was not restored')
end
assert(loading, table.concat(messages, '\n'))
assert(messages[#messages] == 'Dwarf Fortress is loading wanted')
print('Automatic save selection: forked timelines, clamped cards and sibling names passed')
