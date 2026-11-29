-- Owned by Dwarf Fortress Launcher. The selection belongs to this game process.
local save = os.getenv('DF_LAUNCHER_SAVE')
if not save or save == '' then return end

local function load_when_ready()
    if not save then return end
    if not dfhack.gui.getViewscreenByType(df.viewscreen_titlest, 0) and
        not dfhack.gui.getViewscreenByType(df.viewscreen_loadgamest, 0) then
        return
    end
    dfhack.onStateChange.df_launcher_load_save = nil
    local selected = save
    save = nil
    -- DFHack 53.17 gates this script's first interactive invocation. Dispatch
    -- it directly so the launcher can pass a literal name in one invocation.
    dfhack.run_script_with_env(nil, 'load-save', nil, selected)
end

dfhack.onStateChange.df_launcher_load_save = function(code)
    if code == SC_VIEWSCREEN_CHANGED then
        dfhack.timeout(1, 'frames', load_when_ready)
    end
end
load_when_ready()
