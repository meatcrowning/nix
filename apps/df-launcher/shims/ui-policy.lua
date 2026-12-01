--@ module = true
-- Load Workshop code in the caller's DFHack script environment. Keep Workshop
-- files untouched so Steam updates and both hosts use the same local policies.
local P = {}
ui_policy = P
local pending = setmetatable({}, {__mode='k'})
-- DFHack caches module environments even when discovery ran before a world's
-- scripts_modactive paths existed. Retry when overlay discovery asks for widgets.
local function defer(name, env)
    if pending[env] then return end
    local original = getmetatable(env)
    local mt = {}
    for k,v in pairs(original or {}) do mt[k]=v end
    pending[env] = {original=original}
    mt.__index = function(t, key)
        if key == 'OVERLAY_WIDGETS' then
            P.load(name, env)
            return rawget(t, key)
        end
        local index = original and original.__index
        if type(index) == 'function' then return index(t, key) end
        return index and index[key]
    end
    setmetatable(env, mt)
end
function P.load(name, env, ...)
    local own = dfhack.getDFPath() .. '/dfhack-config/scripts/' .. name .. '.lua'
    for _, dir in ipairs(dfhack.internal.getScriptPaths()) do
        local path = dir .. '/' .. name .. '.lua'
        if path ~= own and not dir:find('dfhack%-config/scripts/?$') and dfhack.filesystem.isfile(path) then
            local file = assert(io.open(path, 'r'))
            local source = file:read('*a'):gsub('\r\n', '\n'); file:close()
            local waiting = pending[env]
            if waiting then setmetatable(env, waiting.original); pending[env]=nil end
            source = P.patch(name, source)
            return assert(load(source, '@' .. path, 't', env))(...)
        end
    end
    if env.dfhack_flags and env.dfhack_flags.module then return defer(name, env) end
    error('Workshop script not installed: ' .. name)
end
local function replace(source, old, new)
    local first, last = source:find(old, 1, true)
    assert(first, 'Workshop UI changed; launcher UI policy needs updating: ' .. old)
    return source:sub(1, first-1) .. new .. source:sub(last+1)
end
function P.patch(name, source)
    if name == 'dwarf-talk' then
        -- findScript resolves our wrapper; source identity must remain Workshop.
        source = replace(source, "local path=dfhack.findScript('dwarf-talk')",
            "local path=debug.getinfo(1,'S').source")
        source = replace(source, 'state.speech_turn=nil\n        delivery_time',
            'speech_time()\n        delivery_time')
        source = replace(source, 'function scan_once(force)', [[
-- Count only unpaused wall time, including pause transitions between renders.
local speech_clock, speech_last, speech_paused = 0, dfhack.getTickCount(), game_paused()
local function speech_time()
    local now = dfhack.getTickCount()
    if not speech_paused then speech_clock = speech_clock + math.max(0, now-speech_last) end
    speech_last, speech_paused = now, game_paused()
    return speech_clock
end
dfhack.onStateChange.ulnl_speech_clock = function(code)
    if code == SC_PAUSED or code == SC_UNPAUSED then speech_time() end
end
function scan_once(force)]])
        source = replace(source, 'state.speech_until=dfhack.getTickCount()+4000',
            'state.speech_until=speech_time()+math.min(20000, math.max(8000, #(state.speech_turn and state.speech_turn.text or "")*65))')
        source = replace(source, 'not state.enabled or game_paused() then return end', 'not state.enabled then return end')
        source = replace(source, 'if dfhack.getTickCount()<state.speech_until then', 'if speech_time()<state.speech_until then')
    elseif name == 'dwarf-talk-launcher' then
        -- Herald occupies the same four-column toolbar slot. Stack beneath it;
        -- the native fortress-name header leaves no fourth slot to the right.
        source = replace(source, 'default_pos={x=10,y=1}', 'default_pos={x=10,y=5}')
        source = replace(source, 'version=1,', 'version=2,')
        source = replace(source, 'local text_pen={fg=COLOR_BLACK,bg=COLOR_GREY}',
            'local text_pen={fg=COLOR_WHITE,bg=COLOR_BLACK}')
        source = replace(source, 'dc:fill(0,0,dc.width-1,bottom,{ch=32,fg=COLOR_BLACK,bg=COLOR_GREY})', [[
    dc:fill(0,0,dc.width-1,bottom,{ch=32,fg=COLOR_WHITE,bg=COLOR_BLACK})
    local border={fg=COLOR_BROWN,bg=COLOR_BLACK}
    dc:fill(1,0,dc.width-2,0,{ch=196,fg=border.fg,bg=border.bg})
    dc:fill(1,bottom,dc.width-2,bottom,{ch=196,fg=border.fg,bg=border.bg})
    dc:fill(0,1,0,bottom-1,{ch=179,fg=border.fg,bg=border.bg})
    dc:fill(dc.width-1,1,dc.width-1,bottom-1,{ch=179,fg=border.fg,bg=border.bg})
    for _,corner in ipairs{{0,0,218},{dc.width-1,0,191},{0,bottom,192},{dc.width-1,bottom,217}} do
        dc:seek(corner[1],corner[2]):char(corner[3],border)
    end]])
    elseif name == 'detailed_weather' then
        source = replace(source, 'self.frame.w, self.frame.h = tile.widest + 2, #tile.wrapped + 2', [=[
    self.frame.w, self.frame.h = tile.widest + 2, #tile.wrapped + 2
    -- The minimap is one anchored texture at the top right. Follow its actual
    -- bottom instead of assuming a fixed UI scale or minimap height.
    local gps = df.global.gps
    local right, bottom = gps.dimx-1, 0
    local anchors = gps.screentexpos_anchored
    local texture = anchors and anchors[right*gps.dimy]
    if texture and texture ~= 0 then
        while bottom+1 < gps.dimy and anchors[right*gps.dimy+bottom+1] == texture do bottom=bottom+1 end
    else
        bottom=13
    end
    -- Petitions use a native 3x3 status light, with text alongside it.
    -- Match its actual rendered tiles so dismissed notices reserve no space.
    local petitions = gps.graphical_interface.texpos_petitions_light
    local notice_tiles = {}
    for x=0,2 do
        for y=0,2 do
            local tile = petitions[x][y]
            if tile > 0 then notice_tiles[tile] = true end
        end
    end
    local function notice_bottom(layer)
        if not layer then return end
        for x=math.max(0, right-1-self.frame.w),right-2 do
            for y=bottom+1,gps.dimy-1 do
                if notice_tiles[layer[x*gps.dimy+y]] then bottom=math.max(bottom,y) end
            end
        end
    end
    notice_bottom(gps.screentexpos)
    notice_bottom(gps.screentexpos_lower)
    notice_bottom(anchors)
    if gps.top_in_use then
        notice_bottom(gps.screentexpos_top)
        notice_bottom(gps.screentexpos_top_lower)
        notice_bottom(gps.screentexpos_top_anchored)
    end
    self.frame.l, self.frame.b = nil, nil
    self.frame.r, self.frame.t = 2, bottom+1
    self:updateLayout()]=])
    end
    return source
end
return P
