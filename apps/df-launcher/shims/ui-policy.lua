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
        local emit = [[state.speech_turn=emitted.turns and emitted.turns[1]
            state.speech_until=dfhack.getTickCount()+4000]]
        local bubble = [[function speech_bubble()
    if not state.speech_turn or not state.enabled or game_paused() then return end
    if dfhack.getTickCount()<state.speech_until then return state.speech_turn end
    state.speech_turn=nil
end]]
        local duration = '4000'
        if source:find('function mark_speech_visible(turn)', 1, true) then
            emit = [[local now=dfhack.getTickCount()
            -- Journal delivery can be faster than the configured display time.
            -- Keep a bubble that is still on screen until it has had its time.
            if not state.speech_last_draw or now-state.speech_last_draw>500 or not speech_bubble() then
                state.speech_turn=emitted.turns and emitted.turns[1]
                state.speech_started=now
                state.speech_last_draw=nil
            end]]
            bubble = [[function speech_bubble()
    if not config.speech_bubbles or not state.speech_turn or not state.enabled or game_paused() then return end
    if state.speech_started and dfhack.getTickCount()-state.speech_started<config.speech_bubble_seconds*1000 then
        return state.speech_turn
    end
    state.speech_turn=nil
end
function mark_speech_visible(turn)
    if state.speech_turn~=turn then return end
    local now=dfhack.getTickCount()
    if not state.speech_last_draw then state.speech_started=now end
    state.speech_last_draw=now
end]]
            duration = 'config.speech_bubble_seconds*1000'
        end
        source = replace(source, emit, ([[local turn=emitted.turns and emitted.turns[1]
            if turn then
                speech_bubbles() -- prune expired entries even while the overlay is hidden
                table.insert(state.speech_bubbles,{turn=turn,until_time=speech_time()+%s})
            end]]):format(duration))
        source = replace(source, bubble, [[function speech_bubbles()
    local turns,active={},{}
    local now=speech_time()
    for _,entry in ipairs(state.speech_bubbles or {}) do
        if state.enabled and now<entry.until_time then
            active[#active+1]=entry;turns[#turns+1]=entry.turn
        end
    end
    state.speech_bubbles=active
    return turns
end
function speech_bubble()
    return speech_bubbles()[1]
end]])
        -- Preserve all existing disable/reset/unload cleanup sites.
        source=source:gsub('state%.speech_turn=nil','state.speech_bubbles=nil')
        source = replace(source, 'return {followed=followed,',
            'return {ui_frame=c.ui_frame,ui_expanded=c.ui_expanded==true,followed=followed,')
        source = replace(source, 'function TalkScreen:init()', [[function TalkScreen:init()
    if not state.ui_frame and type(config.ui_frame)=='table' then
        local frame={}
        for _,key in ipairs{'l','r','t','b','w','h'} do
            local value=config.ui_frame[key]
            if type(value)=='number' and value==value and math.abs(value)<10000 then frame[key]=value end
        end
        if frame.w and frame.w>=50 and frame.h and frame.h>=22 then
            state.ui_frame=frame;state.expanded=config.ui_expanded
        end
    end]])
        source = replace(source, 'function place_journal(id)',
            'function place_journal(id,reset)\n    if state.ui_frame and not reset then return end')
        source = replace(source, '    place_journal(selected_id())\nend\nfunction TalkScreen:init()',
            '    place_journal(selected_id(),true)\nend\nfunction TalkScreen:init()')
        source = replace(source, 'if place_journal then place_journal(selected_id()) end',
            'if place_journal then place_journal(selected_id(),true) end')
        source = replace(source, '    save_history(false);view=nil', [[
    if state.ui_frame then
        config.ui_frame=core.copy(state.ui_frame);config.ui_expanded=state.expanded;save_config()
    end
    save_history(false);view=nil]])
    elseif name == 'dwarf-talk-launcher' then
        source=replace(source, [[function SpeechBubble:render(dc)
    talk_module=talk_module or reqscript('dwarf-talk')
    local turn=talk_module.speech_bubble and talk_module.speech_bubble()]], [[function SpeechBubble:render_turn(dc,turn)]])
        source=replace(source, '    if gps.top_in_use then return end\n    local left,top=',
            '    local left,top=')
        source=replace(source, '        if df.global.gps.top_in_use then return end\n', '')
        source=replace(source, [[function SpeechBubble:overlay_ondisable()
    self:clear_atlases()
end]], [[function SpeechBubble:overlay_ondisable()
    self:clear_atlases()
    for _,bubble in pairs(self.bubbles or {}) do bubble:clear_atlases() end
    self.bubbles=nil
end]])
        source=replace(source, 'OVERLAY_WIDGETS={button=TalkLauncher', [[
function SpeechBubble:render(dc)
    talk_module=talk_module or reqscript('dwarf-talk')
    local turns=talk_module.speech_bubbles and talk_module.speech_bubbles() or {}
    local active={}
    for _,turn in ipairs(turns) do active[turn]=true end
    self.bubbles=self.bubbles or {}
    for turn,bubble in pairs(self.bubbles) do
        if not active[turn] then bubble:clear_atlases();self.bubbles[turn]=nil end
    end
    -- Claim the top layer once for the whole batch, not once per conversation.
    if df.global.gps.top_in_use then return end
    for _,turn in ipairs(turns) do
        local bubble=self.bubbles[turn]
        if not bubble then bubble=SpeechBubble{};self.bubbles[turn]=bubble end
        bubble:render_turn(dc,turn)
    end
end

OVERLAY_WIDGETS={button=TalkLauncher]])
        source = replace(source, 'version=1,', 'version=3,')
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
    elseif name == 'herald-button' then
        source = replace(source, 'default_pos     = {x=10, y=1},',
            'version=1, default_pos={x=15,y=1},')
        source = replace(source, '    HeraldButton.super.render(self, dc)',
            "    reqscript('internal/df-launcher/toolbar').shrink_namebar(dfhack.screen,df.global.gps.dimx,df.global.init,df.global.gps.graphical_interface)\n    HeraldButton.super.render(self, dc)")
    elseif name == 'detailed_weather' then
        -- Keep the original plain_map()/hovered_tile() visibility policy. Draw
        -- environmental lines inside the native hover box, never in a panel.
        local first=assert(source:find('function TilePanelOverlay:onRenderFrame(dc, rect)',1,true))
        local last=assert(source:find('function TilePanelOverlay:onRenderBody(dc)',first,true))
        source=source:sub(1,first-1)..[[function TilePanelOverlay:onRenderFrame(dc, rect)
    self.shown=nil
end

]]..source:sub(last)
        source=replace(source, 'if not tile or #tile.spatter == 0 then return end',
            'if not tile then return end')
        source=replace(source, [[    local now = clock_ms()
    if now >= (self.next_find or 0) then
        self.box_left, self.box_last = find_hover_box(dc.width)
        self.next_find = now + HOVER_FIND_MS
    end]], [[    self.box_left, self.box_last = find_hover_box(dc.width)]])
        source=replace(source, 'HOVER_TOP + HOVER_SEARCH_ROWS do',
            'df.global.gps.dimy - 2 do')
        source=replace(source, '        elseif last then\n            break',
            '        elseif last or y >= HOVER_TOP + 5 then\n            break')
        local click_fix = 'ulnl-weather-click-fix'
        if dfhack then
            if not dfhack.findScript(click_fix) and dfhack.isMapLoaded() then
                -- Older saves can opt in via a local script alias keyed by save folder.
                local save = dfhack.getSavePath():match('/([%w_-]+)$')
                if save then click_fix = click_fix .. '-' .. save end
            end
            if dfhack.findScript(click_fix) then
                source = reqscript(click_fix).patch(source, replace)
            end
        end
        source=replace(source, 'tile_info = TileInfoOverlay, tile_panel = TilePanelOverlay',
            'tile_info = TileInfoOverlay')
        source=replace(source, [[desc = 'Names fallen fruit and seeds as spatter in the game\'s hover box.',]],
            [[desc = 'Environmental details and fallen fruit names inside the native tile-hover box.',]])
        source=replace(source, '    if self.box_left then rename_spatter(dc, tile.spatter, self.box_left, self.box_last) end', [[
    if self.box_left then rename_spatter(dc, tile.spatter, self.box_left, self.box_last) end
    local details=reqscript('internal/df-launcher/hover-details')
    local drawn
    self.environment_box,drawn=details.render_hover(dfhack.screen,dc.width,dc.height,
        self.box_left,self.box_last,tile.lines,tile.key,self.environment_box,nil)
    if drawn then details.hide_minimap(df.global.gps,self.environment_box.bounds) end]])

    end
    return source
end
return P
