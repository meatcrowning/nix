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
local root = assert(arg[1], 'Workshop content directory required')
local function patched(name, path)
    local f=assert(io.open(root..'/'..path)); local s=f:read('*a'):gsub('\r\n','\n'); f:close()
    s=policy.patch(name,s)
    assert(load(s, '@'..name, 't', {}))
    return s
end
local talk=patched('dwarf-talk','3824721212/scripts_modinstalled/dwarf-talk.lua')
patched('dwarf-talk-launcher','3824721212/scripts_modinstalled/dwarf-talk-launcher.lua')
local weather=patched('detailed_weather','3838268998/scripts_modactive/detailed_weather.lua')
local now,paused=0,false
local state={enabled=true,speech_turn={speaker_id=1,text='hello'}}
local env={state=state,math=math,SC_PAUSED=7,SC_UNPAUSED=8,
    game_paused=function() return paused end,
    dfhack={getTickCount=function() return now end,onStateChange={}}}
local clock=assert(talk:match('(local speech_clock, speech_last, speech_paused.-)function scan_once'))
local bubble=assert(talk:match('(function speech_bubble%(%)\n.-)local function stop_timer'))
assert(load(clock..'\n'..bubble..'\nreturn speech_time', 'clock', 't', env))()
state.speech_until=8000
now=2000; assert(env.speech_bubble()==state.speech_turn)
paused=true; env.dfhack.onStateChange.ulnl_speech_clock(7)
now=120000; assert(env.speech_bubble()==state.speech_turn)
paused=false; env.dfhack.onStateChange.ulnl_speech_clock(8)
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
