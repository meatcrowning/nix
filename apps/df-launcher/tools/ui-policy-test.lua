-- Offline harness: real Workshop source is parsed, never connected to DF.
local helper_env=setmetatable({}, {__index=_G})
assert(loadfile('apps/df-launcher/shims/ui-policy.lua','t',helper_env))()
-- DFHack reqscript returns the script environment, not the chunk return value.
local policy = assert(helper_env.ui_policy)
for _,name in ipairs{'dwarf-talk','dwarf-talk-launcher','detailed_weather'} do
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
local weather=patched('detailed_weather','3838268998/scripts_modactive/detailed_weather.lua')
local install=assert(talk:match('(local function workshop_install%(%)\n.-\nend)'))
assert(assert(load(install..'\nreturn workshop_install()',
    '@/mods/dwarf-talk/scripts_modinstalled/dwarf-talk.lua','t',
    {type=type,debug=debug,dfhack={findScript=function() return '/game/dfhack-config/scripts/dwarf-talk.lua' end}}))())
local button_attrs
assert(load(assert(launcher:match('(TalkLauncher.ATTRS{.-})\nfunction TalkLauncher:init')),
    'button','t',{TalkLauncher={ATTRS=function(attrs) button_attrs=attrs end}}))()
-- Herald's 4x3 button uses x=10,y=1. Both buttons must stay left of the
-- native fortress-name header and their rectangles must not intersect.
assert(button_attrs.default_pos.x==10)
assert(button_attrs.default_pos.y>3 and button_attrs.default_pos.y+button_attrs.frame.h<9)
assert(button_attrs.version~=1) -- migrate the existing saved overlapping position
local now,paused=0,false
local state={enabled=true,speech_turn={speaker_id=1,text='hello'}}
local env={state=state,math=math,SC_PAUSED=7,SC_UNPAUSED=8,
    game_paused=function() return paused end,
    dfhack={getTickCount=function() return now end,onStateChange={}}}
local clock=assert(talk:match('(local speech_clock, speech_last, speech_paused.-)function scan_once'))
local bubble=assert(talk:match('(function speech_bubble%(%)\n.-)local function stop_timer'))
local lifecycle=assert(talk:match('(dfhack.onStateChange.dwarf_talk=function%(code%).-)if not state.model then'))
assert(load(clock..'\n'..bubble..'\nlocal function delivery_time() end\n'..lifecycle,
    'clock', 't', env))()
state.speech_until=8000
now=2000; assert(env.speech_bubble()==state.speech_turn)
paused=true; env.dfhack.onStateChange.ulnl_speech_clock(7); env.dfhack.onStateChange.dwarf_talk(7)
now=120000; assert(env.speech_bubble()==state.speech_turn)
paused=false; env.dfhack.onStateChange.ulnl_speech_clock(8); env.dfhack.onStateChange.dwarf_talk(8)
now=125999; assert(env.speech_bubble()==state.speech_turn)
now=126000; assert(env.speech_bubble()==nil)
-- Exercise the actual placement code at different UI sizes and minimap heights.
local layout=assert(weather:match('(local gps = df.global.gps\n    local right, bottom.-self:updateLayout%(%))'))
for _,dims in ipairs{{120,60,15},{200,90,24},{80,40,10}} do
    local w,h,minimap_bottom=table.unpack(dims)
    local anchors={}
    for y=0,minimap_bottom do anchors[(w-1)*h+y]=42 end
    local tiles={[0]={[0]=100,[1]=101,[2]=102},
        [1]={[0]=103,[1]=104,[2]=105},[2]={[0]=106,[1]=107,[2]=108}}
    local gps={dimx=w,dimy=h,screentexpos_anchored=anchors,
        graphical_interface={texpos_petitions_light=tiles}}
    local view={frame={w=20,l=4,b=5},updateLayout=function() end}
    local place=assert(load(layout,'layout','t',{df={global={gps=gps}},self=view,math=math}))
    place()
    assert(view.frame.r==2 and view.frame.t==minimap_bottom+1 and view.frame.l==nil and view.frame.b==nil)
    for _,layer in ipairs{'screentexpos','screentexpos_lower','screentexpos_anchored',
            'screentexpos_top','screentexpos_top_lower','screentexpos_top_anchored'} do
        local screen=layer=='screentexpos_anchored' and anchors or {}
        gps[layer]=screen
        gps.top_in_use=true
        -- A three-row native notice below the minimap.
        for x=0,2 do
            for y=0,2 do screen[(w-5+x)*h+minimap_bottom+1+y]=tiles[x][y] end
        end
        place(); assert(view.frame.t==minimap_bottom+4,layer)
        if layer:find('_top') then
            gps.top_in_use=false
            place(); assert(view.frame.t==minimap_bottom+1,'ignore stale top layer')
        end
        for x=0,2 do
            for y=0,2 do screen[(w-5+x)*h+minimap_bottom+1+y]=nil end
        end
        place(); assert(view.frame.t==minimap_bottom+1,'notice dismissed')
    end
end
print('Workshop parsing, pause lifetime, expiry, minimap and petitions placement passed')
