--@ module = true
-- Extend only a positively identified native tile-hover frame. The caller owns
-- plain-map visibility and the hovered tile; no independent floating panel.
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
function extend_hover(screen,width,height,text_left,last,lines)
    if not text_left or not last or #lines==0 then return false end
    local interior=screen.readTile(text_left,last)
    if not interior or not interior.tile or interior.tile==0 then return false end
    local bottom,edge
    for y=last+1,math.min(height-1,last+3) do
        local pen=screen.readTile(text_left,y)
        local next_pen=screen.readTile(text_left+1,y)
        if pen and pen.tile and pen.tile~=0 and pen.tile~=interior.tile and
                next_pen and next_pen.tile==pen.tile then bottom=y;edge=pen;break end
    end
    if not bottom then return false end
    local left,right
    for x=text_left-1,math.max(0,text_left-3),-1 do
        local pen=screen.readTile(x,bottom)
        if not pen or not pen.tile or pen.tile==0 then return false end
        if pen.tile~=edge.tile then left=x;break end
    end
    if not left then return false end -- rejects the centered minimap elevation footer
    for x=text_left+1,width-1 do
        local pen=screen.readTile(x,bottom)
        if not pen or not pen.tile or pen.tile==0 then return false end
        if pen.tile~=edge.tile then right=x;break end
    end
    if not right or right-text_left<5 then return false end
    local pieces=wrapped(lines,right-text_left-1)
    local count=math.min(#pieces,height-bottom-1)
    if count<1 then return false end
    if count<#pieces then pieces[count]=pieces[count]:sub(1,right-text_left-4)..'...' end
    local new_bottom=bottom+count
    local side_left,side_right=screen.readTile(left,last),screen.readTile(right,last)
    local lower_left,lower_right=screen.readTile(left,bottom),screen.readTile(right,bottom)
    local background={ch=32,tile=interior.tile,fg=interior.fg,bg=interior.bg,bold=interior.bold}
    for y=last+1,new_bottom-1 do
        screen.paintTile(side_left,left,y);screen.paintTile(side_right,right,y)
        for x=left+1,right-1 do screen.paintTile(background,x,y) end
    end
    for x=left+1,right-1 do screen.paintTile(edge,x,new_bottom) end
    screen.paintTile(lower_left,left,new_bottom);screen.paintTile(lower_right,right,new_bottom)
    for n=1,count do
        for i=1,#pieces[n] do
            screen.paintTile({ch=pieces[n]:byte(i),tile=interior.tile,
                fg=interior.fg,bg=interior.bg,bold=interior.bold},text_left+i-1,last+n)
        end
    end
    return true
end
