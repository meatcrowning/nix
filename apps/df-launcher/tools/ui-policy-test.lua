-- Offline harness: real Workshop source is parsed, never connected to DF.
local helper_env=setmetatable({}, {__index=_G})
assert(loadfile('apps/df-launcher/shims/ui-policy.lua','t',helper_env))()
-- DFHack reqscript returns the script environment, not the chunk return value.
local policy = assert(helper_env.ui_policy)
for _,name in ipairs{'dwarf-talk','dwarf-talk-launcher','detailed_weather','herald-button'} do
    local received
    local env={reqscript=function(module)
        assert(module=='internal/df-launcher/ui-policy')
        return {ui_policy={load=function(actual,caller,...)
            assert(actual==name and caller~=helper_env)
            received={...}
        end}}
    end}
    assert(loadfile('apps/df-launcher/shims/'..name..'-ui.lua','t',env))('probe')
    assert(received[1]=='probe')
end
-- Reproduce DFHack caching an environment during title-screen discovery,
-- before the world's scripts_modactive directory is part of the search path.
local available=false
local paths={'/game/dfhack-config/scripts'}
helper_env.dfhack={getDFPath=function() return '/game' end,
    internal={getScriptPaths=function() return paths end},
    filesystem={isfile=function(path) return available and path=='/mods/scripts_modactive/loader-fixture.lua' end}}
helper_env.io={open=function()
    return {read=function() return 'OVERLAY_WIDGETS={weather=true}; inherited=math.max(1,2)' end,
        close=function() end}
end}
local cached=setmetatable({dfhack_flags={module=true}}, {__index=_G})
policy.load('loader-fixture',cached)
assert(cached.OVERLAY_WIDGETS==nil)
assert(cached.math==math)
available=true; paths[2]='/mods/scripts_modactive'
assert(cached.OVERLAY_WIDGETS.weather and cached.inherited==2)
assert(cached.math==math)
helper_env.io=nil; helper_env.dfhack=nil
local root = assert(arg[1], 'Workshop content directory required')
local function patched(name, path)
    local f=assert(io.open(path)); local s=f:read('*a'):gsub('\r\n','\n'); f:close()
    s=policy.patch(name,s)
    assert(load(s, '@'..name, 't', {}))
    return s
end
local talk_root=(arg[2] or root..'/3824721212')..'/scripts_modinstalled'
local talk=patched('dwarf-talk',talk_root..'/dwarf-talk.lua')
local launcher=patched('dwarf-talk-launcher',talk_root..'/dwarf-talk-launcher.lua')
local herald=patched('herald-button',root..'/3682900869/scripts_modinstalled/herald-button.lua')
local weather=patched('detailed_weather',root..'/3838268998/scripts_modactive/detailed_weather.lua')
assert(not weather:find('function TileInfoOverlay:onInput()',1,true))
local click_fix = 'ulnl-weather-click-fix'
local mod = {}
assert(loadfile('apps/df-launcher/weather-click-fix/scripts_modactive/'..click_fix..'.lua','t',mod))()
helper_env.dfhack={findScript=function(name) assert(name==click_fix); return name..'.lua' end}
helper_env.reqscript=function(name) assert(name==click_fix); return mod end
weather=patched('detailed_weather',root..'/3838268998/scripts_modactive/detailed_weather.lua')
local active_mod_weather = weather
helper_env.dfhack={
    findScript=function(name) if name==click_fix..'-old-save' then return name..'.lua' end end,
    isMapLoaded=function() return true end,
    getSavePath=function() return '/game/save/old-save' end,
}
helper_env.reqscript=function(name) assert(name==click_fix..'-old-save'); return mod end
assert(patched('detailed_weather',root..'/3838268998/scripts_modactive/detailed_weather.lua')==active_mod_weather)
helper_env.dfhack=nil
helper_env.reqscript=nil
local install=assert(talk:match('(local function workshop_install%(%)\n.-\nend)'))
assert(assert(load(install..'\nreturn workshop_install()',
    '@/mods/dwarf-talk/scripts_modinstalled/dwarf-talk.lua','t',
    {type=type,debug=debug,dfhack={findScript=function() return '/game/dfhack-config/scripts/dwarf-talk.lua' end}}))())
local button_attrs
assert(load(assert(launcher:match('(TalkLauncher.ATTRS{.-})\nfunction TalkLauncher:init')),
    'button','t',{TalkLauncher={ATTRS=function(attrs) button_attrs=attrs end}}))()
local herald_attrs
assert(load('HeraldButton.ATTRS'..assert(herald:match('HeraldButton.ATTRS(%b{})')),
    'herald','t',{HeraldButton={ATTRS=function(attrs) herald_attrs=attrs end},LOGO_COLS=4,LOGO_ROWS=3}))()
assert(button_attrs.default_pos.x==10 and button_attrs.default_pos.y==1)
assert(herald_attrs.default_pos.x==15 and herald_attrs.default_pos.y==1)
assert(button_attrs.version==3 and herald_attrs.version==1)
local now,paused=0,false
local first,second={speaker_id=1,text='one'},{speaker_id=2,text='two'}
local state={enabled=true}
local env={state=state,config={speech_bubble_seconds=4},math=math,table=table,ipairs=ipairs,SC_PAUSED=7,SC_UNPAUSED=8,
    game_paused=function() return paused end,
    dfhack={getTickCount=function() return now end,onStateChange={}}}
local clock=assert(talk:match('(local speech_clock, speech_last, speech_paused.-)function scan_once'))
local bubble=assert(talk:match('(function speech_bubbles%(%)\n.-)local function stop_timer'))
local lifecycle=assert(talk:match('(dfhack.onStateChange.dwarf_talk=function%(code%).-)if not state.model then'))
local emission=assert(talk:match('(local turn=emitted.turns and emitted.turns%[1%].-)\n        end\n        inbox.add'))
assert(load(clock..'\n'..bubble..'\nlocal function delivery_time() end\n'..lifecycle..
    '\nfunction emit(turns) local emitted={turns=turns}\n'..emission..'\nend', 'clock', 't', env))()
local third={speaker_id=3,text='another conversation'}
env.emit{first,second};assert(env.speech_bubble()==first)
now=1000;env.emit{third,second}
local turns=env.speech_bubbles()
assert(#turns==2 and turns[1]==first and turns[2]==third)
now=3999;assert(#env.speech_bubbles()==2)
paused=true; env.dfhack.onStateChange.ulnl_speech_clock(7); env.dfhack.onStateChange.dwarf_talk(7)
now=120000;assert(#env.speech_bubbles()==2)
paused=false; env.dfhack.onStateChange.ulnl_speech_clock(8); env.dfhack.onStateChange.dwarf_talk(8)
now=120001;turns=env.speech_bubbles()
assert(#turns==1 and turns[1]==third) -- the second conversation has its own expiry
now=121001;assert(#env.speech_bubbles()==0) -- later turns remain journal-only
env.emit{first,second};state.enabled=false;assert(#env.speech_bubbles()==0)
state.enabled=true;assert(#env.speech_bubbles()==0)
if talk:find('until_time=speech_time()+config.speech_bubble_seconds*1000',1,true) then
    env.config.speech_bubble_seconds=2
    env.emit{first}
    now=123000;assert(env.speech_bubble()==first)
    now=123001;assert(env.speech_bubble()==nil)
end
-- Execute the real restore/dismiss paths with a persisted frame across fresh states.
local function copy(t) local out={};for k,v in pairs(t) do out[k]=v end;return out end
local config={}
local saved
local ui={state={},config=config,core={copy=copy},math=math,type=type,ipairs=ipairs,
    TalkScreen={},save_config=function() saved=copy(config.ui_frame) end,save_history=function() end}
local restore=assert(talk:match('(function TalkScreen:init%(%)\n.-)    self.ui_version'))..'end'
local dismiss=assert(talk:match('(function TalkScreen:onDismiss%(%)\n.-)function show_window'))
assert(load(restore..'\n'..dismiss,'window','t',ui))()
local resized={l=7,t=9,w=75,h=35}
ui.TalkScreen.onDismiss{subviews={window={frame=resized}}}
assert(saved.l==7 and saved.t==9 and saved.w==75 and saved.h==35)
ui.state={};ui.config={ui_frame=saved}
ui.TalkScreen.init({})
assert(ui.state.ui_frame.l==7 and ui.state.ui_frame.w==75)
ui.state={};ui.config={ui_frame={l='bad',w=0/0,h=35}}
ui.TalkScreen.init({});assert(ui.state.ui_frame==nil)
-- Native hover augmentation keeps the original visibility gate and removes the floating panel.
local panel=assert(weather:match('(function TilePanelOverlay:onRenderFrame%(dc, rect%).-)function TilePanelOverlay:onRenderBody'))
assert(panel:find('self.shown=nil',1,true) and not panel:find('super',1,true))
local hover=assert(weather:match('(function TileInfoOverlay:onRenderFrame%(dc%).-)local draw_tile_info'))
local plain,hovered,calls,native=false,0,0,false
local hover_env={TileInfoOverlay={},plain_map=function() return plain end,
    hovered_tile=function() hovered=hovered+1;return {spatter={},lines={'8 C underground'}} end,
    clock_ms=function() return 0 end,HOVER_FIND_MS=250,
    find_hover_box=function() if native then return 46,5 end end,rename_spatter=function() end,
    dfhack={screen={}},df={global={gps={}}},reqscript=function(name)
        assert(name=='internal/df-launcher/hover-details')
        return {render_hover=function() calls=calls+1;return {bounds={}},true end,hide_minimap=function() end}
    end}
assert(load(hover,'hover-visibility','t',hover_env))()
local widget={}
hover_env.TileInfoOverlay.onRenderFrame(widget,{width=80,height=40})
assert(hovered==0 and calls==0)
plain=true;hover_env.TileInfoOverlay.onRenderFrame(widget,{width=80,height=40})
assert(hovered==1 and calls==1) -- no native tooltip: details still render
native=true;widget.next_find=250
hover_env.TileInfoOverlay.onRenderFrame(widget,{width=80,height=40})
assert(calls==2 and widget.box_left==46 and widget.box_last==5)
plain=false;hover_env.TileInfoOverlay.onRenderFrame(widget,{width=80,height=40})
assert(calls==2) -- other windows/panels still suppress the combined box
print('Workshop startup, first-turn pause timer, journal geometry and hover visibility passed')

-- Native item lists can extend beyond the original 14-row spatter scan.
local scan=assert(weather:match('(local function find_hover_box.-)\n\n%-%- The text'))
local scan_env={HOVER_TOP=3,HOVER_SEARCH_ROWS=14,math=math,
    df={global={gps={dimy=40}}},
    row_text_start=function(y) if y>=5 and y<=24 then return 46 end end}
local find_box=assert(load(scan..'\nreturn find_hover_box', 'tall-hover', 't', scan_env))()
local left,last=find_box(80)
assert(left==46 and last==24)

-- Execute the actual batch and graphics paint paths against a scratch top layer.
local batch=assert(launcher:match('(function SpeechBubble:render%(dc%).-)OVERLAY_WIDGETS='))
local render_turn=assert(launcher:match('(function SpeechBubble:render_turn.-)\nfunction SpeechBubble:render%(dc%)'))
local paint=assert(launcher:match('(local function paint_speech.-)function SpeechBubble:render_turn'))
local gps={dimx=80,dimy=40,top_in_use=false,screentexpos_top={}}
local active={first,third}
local made,cleared=0,0
local class={}
class.__index=class
function class:clear_atlases() cleared=cleared+1 end
function class:speech_atlas()
    local tiles={};for i=1,18 do tiles[i]=1 end
    return {width=6,height=3,handles={101},tiles=tiles,texpos={}}
end
setmetatable(class,{__call=function()
    made=made+1
    return setmetatable({subviews={bubble={subviews={generated_speech={}}}}},class)
end})
local graphics=setmetatable({SpeechBubble=class,df={global={gps=gps}},
    talk_module={speech_bubbles=function() return active end},
    speaker_position=function(id) return id==1 and 20 or 50,20,21 end,
    dfhack={screen={inGraphicsMode=function() return true end},textures={
        createTileset=function() end,deleteHandle=function() end,
        getTexposByHandle=function(h) return h end}}}, {__index=_G})
assert(load(paint..render_turn..batch,'simultaneous-speech','t',graphics))()
local overlay=setmetatable({},class)
local dc={width=80,height=40,x1=0,y1=0}
overlay:render(dc)
assert(made==2 and gps.top_in_use)
assert(gps.screentexpos_top[17*40+17]==101 and gps.screentexpos_top[47*40+17]==101)
gps.top_in_use=false;active={third};overlay:render(dc)
assert(made==2 and cleared==1 and overlay.bubbles[first]==nil)
gps.top_in_use=false;active={};overlay:render(dc)
assert(cleared==2 and next(overlay.bubbles)==nil)
print('Concurrent first-turn graphics, independent expiry and atlas cleanup passed')
-- Input forgets the cached plain-map answer, so a click that opens a sheet
-- hides the environmental box on the next frame rather than 100 ms later.
local cached=assert(weather:match('(local PLAIN_MAP_MS.-return plain_map_known\nend)'))
local input=assert(weather:match('(function TileInfoOverlay:onInput%(%).-\nend)'))
local ms,open=0,false
local plain_env={TileInfoOverlay={},pairs=pairs,ipairs=ipairs,type=type,pcall=pcall,
    clock_ms=function() return ms end,
    df={global={game={main_interface={}}}},
    dfhack={isMapLoaded=function() return true end,
        gui={matchFocusString=function() return not open end}}}
assert(load(cached..'\n'..input..
    '\nfunction check() return plain_map() end','plain','t',plain_env))()
assert(plain_env.check()==true)
open=true;ms=10;assert(plain_env.check()==true) -- cached without input
assert(plain_env.TileInfoOverlay.onInput()==false)
assert(plain_env.check()==false)
print('Environmental box hides on the frame after input')
