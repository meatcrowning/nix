--@ module = true
-- The mod owns visibility. Native tooltip paint supplies names/style when it
-- exists, but must never gate the environmental information itself.
local function wrapped(lines,width)
    local out={}
    for _,line in ipairs(lines) do
        while #line>width do
            local at=width
            while at>1 and line:sub(at,at)~=' ' do at=at-1 end
            if at==1 then at=width end
            out[#out+1]=line:sub(1,at):gsub('%s+$','')
            line=line:sub(at+1):gsub('^%s+','')
        end
        out[#out+1]=line
    end
    return out
end
local function capture(screen,width,height,text_left,last)
    if not text_left or not last or last<4 then return end
    local inside=screen.readTile(text_left,last)
    if not inside then return end
    local bottom,edge,top,left,right
    -- Repainted spatter text uses DFHack's plain background, while native
    -- padding keeps the themed texture. Only corners identify a frame edge.
    for y=last+1,math.min(height-1,last+4) do
        local p,q=screen.readTile(text_left,y),screen.readTile(text_left+1,y)
        if p and p.tile and p.tile~=0 and q and q.tile==p.tile then
            local l,r
            for x=text_left-1,0,-1 do
                local v=screen.readTile(x,y)
                if not v or not v.tile or v.tile==0 then break end
                if v.tile~=p.tile then l=x;break end
            end
            for x=text_left+1,width-1 do
                local v=screen.readTile(x,y)
                if not v or not v.tile or v.tile==0 then break end
                if v.tile~=p.tile then r=x;break end
            end
            if l and r and r-l>=8 then
                local ls,rs=screen.readTile(l,last),screen.readTile(r,last)
                if ls and rs and screen.readTile(l,y).tile~=ls.tile and
                        screen.readTile(r,y).tile~=rs.tile then
                    bottom,edge,left,right=y,p,l,r;break
                end
            end
        end
    end
    if not bottom then return end
    local ls,rs=screen.readTile(left,last),screen.readTile(right,last)
    for y=last-1,3,-1 do
        local l,r=screen.readTile(left,y),screen.readTile(right,y)
        if l and r and l.tile~=ls.tile and r.tile~=rs.tile then top=y;break end
    end
    if not top or top>7 then return end
    local names={}
    for y=top+1,last do
        local chars={}
        for x=text_left,right-2 do
            local p=screen.readTile(x,y)
            chars[#chars+1]=string.char(p and p.ch and p.ch>0 and p.ch<256 and p.ch or 32)
        end
        local text=table.concat(chars):gsub('%s+$','')
        if text~='' then names[#names+1]=text end
    end
    return {left=left,right=right,top=top,names=names,
        style={lt=screen.readTile(left,top),rt=screen.readTile(right,top),
            lb=screen.readTile(left,bottom),rb=screen.readTile(right,bottom),
            l=screen.readTile(left,last),r=screen.readTile(right,last),
            t=screen.readTile(text_left,top),b=edge,
            bg={ch=32,tile=inside.tile,fg=inside.fg,bg=inside.bg,bold=inside.bold}}}
end
local function hud_right(screen,width)
    for x=13,24 do
        local corner,edge,next_edge=screen.readTile(x,3),screen.readTile(x+1,3),screen.readTile(x+2,3)
        if corner and edge and next_edge and corner.tile and edge.tile and
                corner.tile~=0 and edge.tile~=0 and corner.tile~=edge.tile and next_edge.tile==edge.tile then
            for right=x+2,width-1 do
                local p=screen.readTile(right,3)
                if not p or p.tile~=edge.tile then return right end
            end
        end
    end
    return width-1
end
local function default_style()
    local f=require('gui').FRAME_INTERIOR_MEDIUM()
    return {lt=f.lt_frame_pen,rt=f.rt_frame_pen,lb=f.lb_frame_pen,rb=f.rb_frame_pen,
        l=f.l_frame_pen or f.v_frame_pen or f.frame_pen,r=f.r_frame_pen or f.v_frame_pen or f.frame_pen,
        t=f.t_frame_pen or f.h_frame_pen or f.frame_pen,b=f.b_frame_pen or f.h_frame_pen or f.frame_pen,
        bg={ch=32,fg=7,bg=0}}
end
function render_hover(screen,width,height,text_left,last,lines,key,cache,fallback)
    -- ASCII maps are glyphs, so the native box cannot be told from them.
    if screen.inGraphicsMode and not screen.inGraphicsMode() then return cache,false end
    if #lines==0 or width<12 or height<10 then return cache,false end
    cache=cache or {}
    if cache.key~=key then cache.names={};cache.key=key end
    -- Text capture is deliberately independent of border texture matching:
    -- interface mods can replace the native nine-slice paint.
    local native=capture(screen,width,height,text_left,last)
    if not native and text_left and last then
        local names,first={},nil
        for y=3,last do
            local chars={}
            for x=text_left,hud_right(screen,width)-2 do
                local p=screen.readTile(x,y)
                chars[#chars+1]=string.char(p and p.ch and p.ch>0 and p.ch<256 and p.ch or 32)
            end
            local text=table.concat(chars):gsub('%s+$','')
            if text~='' then first=first or y;names[#names+1]=text end
        end
        if first and first<=8 then
            native={left=math.max(0,text_left-2),right=hud_right(screen,width),top=math.max(3,first-2),names=names,style=cache.style}
        end
    end
    if native then
        cache.left,cache.right,cache.top,cache.style=native.left,native.right,native.top,native.style
        cache.right_gap=width-native.right
        cache.names={}
        for _,name in ipairs(native.names) do
            if not (cache.drawn and cache.drawn[name]) then cache.names[#cache.names+1]=name end
        end
    end
    if cache.screen_width~=width then
        cache.default_right=hud_right(screen,width);cache.screen_width=width
    end
    local box_width=math.min(cache.right and cache.right-cache.left+1 or 61,width-1)
    local right=math.min(width-1,cache.right_gap and width-cache.right_gap or cache.default_right)
    box_width=math.min(box_width,right+1)
    local left=right-box_width+1
    local top=math.min(cache.top or 4,height-5)
    if cache.lines~=lines or cache.render_names~=cache.names or cache.wrap_width~=box_width then
        local merged={}
        for _,name in ipairs(cache.names or {}) do merged[#merged+1]=name end
        for _,line in ipairs(lines) do merged[#merged+1]=line end
        cache.pieces=wrapped(merged,box_width-4)
        cache.drawn={}
        for _,line in ipairs(wrapped(lines,box_width-4)) do cache.drawn[line]=true end
        cache.lines,cache.render_names,cache.wrap_width=lines,cache.names,box_width
    end
    local pieces=cache.pieces
    local count=math.min(#pieces,height-top-4)
    if count<#pieces then pieces[count]=pieces[count]:sub(1,box_width-7)..'...' end
    local bottom=top+count+3
    local style=cache.style or fallback or default_style()
    cache.style=style
    for y=top+1,bottom-1 do
        screen.paintTile(style.l,left,y);screen.paintTile(style.r,right,y)
        for x=left+1,right-1 do screen.paintTile(style.bg,x,y) end
    end
    for x=left+1,right-1 do screen.paintTile(style.t,x,top);screen.paintTile(style.b,x,bottom) end
    screen.paintTile(style.lt,left,top);screen.paintTile(style.rt,right,top)
    screen.paintTile(style.lb,left,bottom);screen.paintTile(style.rb,right,bottom)
    for n=1,count do
        for i=1,#pieces[n] do
            -- A texture in this pen replaces the glyph in graphics mode.
            screen.paintTile({ch=pieces[n]:byte(i),
                fg=style.bg.fg,bg=style.bg.bg,bold=style.bg.bold},left+1+i,top+1+n)
        end
    end
    cache.bounds={left=left,right=right,top=top,bottom=bottom}
    return cache,true
end
function hide_minimap(gps,bounds)
    -- Like the native tile tooltip, this box replaces the minimap while shown.
    local anchors=gps.screentexpos_anchored
    if not anchors then return end
    local right,height=gps.dimx-1,gps.dimy
    local texture=anchors[right*height]
    if not texture or texture==0 then return end
    local left,bottom=right,0
    while left>0 and anchors[(left-1)*height]==texture do left=left-1 end
    while bottom+1<height and anchors[right*height+bottom+1]==texture do bottom=bottom+1 end
    if left==right or bottom==0 or bounds.left>right or bounds.top>bottom or bounds.right<left then return end
    for x=left,right do for y=0,bottom do
        local i=x*height+y
        if anchors[i]==texture then anchors[i]=0 end
    end end
end
