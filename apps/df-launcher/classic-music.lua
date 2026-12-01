-- A run-local observer for classic-music.so; no external player or audio IPC.
local path = os.getenv('DF_CLASSIC_MUSIC_STATE')
if not path then return end
local MOD = 'ulnl_classic_music'
local DISABLED, SILENT, TITLE, FORTRESS = -2, -1, 101, 102
local initial = true
local profile = os.getenv('DF_LAUNCHER_MOD_PROFILE')
if profile then
    local data = require('json').decode_file(profile)
    initial = false
    for _, id in ipairs(data.mods or data) do
        if id == MOD then initial = true end
    end
end

local function enabled()
    if not dfhack.isWorldLoaded() then return initial end
    for _, id in ipairs(df.global.world.object_loader.object_load_order_id) do
        if (type(id) == 'string' and id or id.value) == MOD then return true end
    end
    return false
end

local function classify()
    if not enabled() then return DISABLED end
    -- Inspect the native screen chain so DFHack dialogs keep their parent's
    -- music, and embark screens win over the loaded world's game mode.
    local screen = dfhack.gui.getCurViewscreen(true)
    while screen do
        for _, name in ipairs{'viewscreen_choose_start_sitest', 'viewscreen_setupdwarfgamest',
                'viewscreen_setupadventurest', 'viewscreen_dungeonmodest', 'viewscreen_adventure_logst'} do
            if df[name] and df[name]:is_instance(screen) then return SILENT end
        end
        for _, name in ipairs{'viewscreen_titlest', 'viewscreen_new_regionst',
                'viewscreen_legendsst', 'viewscreen_export_graphical_mapst'} do
            if df[name] and df[name]:is_instance(screen) then return TITLE end
        end
        if df.viewscreen_dwarfmodest:is_instance(screen) then return FORTRESS end
        screen = screen.parent
    end
    if dfhack.isMapLoaded() and df.global.gamemode == df.game_mode.DWARF then return FORTRESS end
    return SILENT
end

local previous
local function publish()
    local mode = classify()
    if mode == previous then return end
    local file = assert(io.open(path .. '.new', 'w'))
    file:write(tostring(mode), '\n')
    assert(file:close())
    assert(os.rename(path .. '.new', path))
    previous = mode
end

generation = (generation or 0) + 1
local token = generation
local function poll()
    if token ~= generation then return end
    publish()
    dfhack.timeout(1, 'frames', poll)
end
dfhack.onStateChange.ulnl_classic_music = function() publish() end
poll()
