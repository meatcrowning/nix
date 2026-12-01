-- Offline harness: real Workshop source is parsed, never connected to DF.
local policy = dofile('apps/df-launcher/shims/ui-policy.lua')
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
    local w,h,bottom=table.unpack(dims)
    local anchors={}
    for y=0,bottom do anchors[(w-1)*h+y]=42 end
    local view={frame={w=20,l=4,b=5},updateLayout=function() end}
    assert(load(layout,'layout','t',{df={global={gps={dimx=w,dimy=h,screentexpos_anchored=anchors}}},self=view}))()
    assert(view.frame.r==2 and view.frame.t==bottom+1 and view.frame.l==nil and view.frame.b==nil)
end
print('Workshop parsing, pause lifetime, expiry and minimap anchoring passed')
