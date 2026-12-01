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
    local f=assert(io.open(root..'/'..path)); local s=f:read('*a'):gsub('\r\n','\n'); f:close()
    s=policy.patch(name,s)
    assert(load(s, '@'..name, 't', {}))
    return s
end
local talk=patched('dwarf-talk','3824721212/scripts_modinstalled/dwarf-talk.lua')
local launcher=patched('dwarf-talk-launcher','3824721212/scripts_modinstalled/dwarf-talk-launcher.lua')
local herald=patched('herald-button','3682900869/scripts_modinstalled/herald-button.lua')
local weather=patched('detailed_weather','3838268998/scripts_modactive/detailed_weather.lua')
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
local env={state=state,math=math,table=table,ipairs=ipairs,SC_PAUSED=7,SC_UNPAUSED=8,
    game_paused=function() return paused end,
    dfhack={getTickCount=function() return now end,onStateChange={}}}
local clock=assert(talk:match('(local speech_clock, speech_last, speech_paused.-)function scan_once'))
local bubble=assert(talk:match('(function speech_bubble%(%)\n.-)local function stop_timer'))
local lifecycle=assert(talk:match('(dfhack.onStateChange.dwarf_talk=function%(code%).-)if not state.model then'))
local emission=assert(talk:match('(state.speech_turn=emitted.turns and emitted.turns%[1%]\n%s*state.speech_until=speech_time%(%)%+4000)'))
assert(load(clock..'\n'..bubble..'\nlocal function delivery_time() end\n'..lifecycle..
    '\nfunction emit(turns) local emitted={turns=turns}\n'..emission..'\nend', 'clock', 't', env))()
env.emit{first,second};assert(env.speech_bubble()==first)
now=3999; assert(env.speech_bubble()==first)
paused=true; env.dfhack.onStateChange.ulnl_speech_clock(7); env.dfhack.onStateChange.dwarf_talk(7)
now=120000; assert(env.speech_bubble()==first)
paused=false; env.dfhack.onStateChange.ulnl_speech_clock(8); env.dfhack.onStateChange.dwarf_talk(8)
now=120001; assert(env.speech_bubble()==nil) -- the other turns stay journal-only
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
