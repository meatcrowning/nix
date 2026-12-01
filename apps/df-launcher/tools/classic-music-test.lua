-- Lua 5.3+; mocks DFHack, never connects to a game or touches audio.
local source, path = ...
local callbacks, world_loaded, map_loaded = {}, false, false
local current = {kind='viewscreen_titlest'}
local env = setmetatable({os=setmetatable({getenv=function(key)
    if key=='DF_CLASSIC_MUSIC_STATE' then return path end
end},{__index=os})}, {__index=_G})
local df={global={world={object_loader={object_load_order_id={{value='ulnl_classic_music'}}}},gamemode=0},game_mode={DWARF=0}}
for _,name in ipairs{'viewscreen_titlest','viewscreen_new_regionst','viewscreen_legendsst',
        'viewscreen_export_graphical_mapst','viewscreen_dwarfmodest','viewscreen_choose_start_sitest',
        'viewscreen_setupdwarfgamest','viewscreen_setupadventurest','viewscreen_dungeonmodest',
        'viewscreen_adventure_logst'} do
    df[name]={is_instance=function(_,screen) return screen.kind==name end}
end
env.df=df
env.dfhack={isWorldLoaded=function() return world_loaded end,isMapLoaded=function() return map_loaded end,
    onStateChange={},gui={getCurViewscreen=function() return current end},
    timeout=function(_,_,fn) callbacks[#callbacks+1]=fn end}
assert(loadfile(source,'t',env))()
local function expect(kind,mode,parent)
    current={kind=kind,parent=parent}
    env.dfhack.onStateChange.ulnl_classic_music()
    local f=assert(io.open(path));assert(f:read('*n')==mode,kind);f:close()
end
expect('viewscreen_titlest',101)
expect('viewscreen_new_regionst',101)
world_loaded=true
expect('viewscreen_legendsst',101)
expect('viewscreen_choose_start_sitest',-1)
expect('viewscreen_setupdwarfgamest',-1)
expect('viewscreen_setupadventurest',-1)
expect('viewscreen_dungeonmodest',-1)
map_loaded=true
expect('viewscreen_dwarfmodest',102)
expect('management-dialog',102,{kind='viewscreen_dwarfmodest'})
df.global.world.object_loader.object_load_order_id={}
expect('viewscreen_dwarfmodest',-2)
world_loaded=false;map_loaded=false
expect('viewscreen_titlest',101)
print('classic music screen classification and inactive-world isolation passed')
