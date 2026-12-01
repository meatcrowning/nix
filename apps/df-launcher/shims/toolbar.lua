--@ module = true
-- The native HUD is one shared frame, including controls. Shorten only its
-- left edge and shift the name into the following blank columns; leave all
-- population, stocks and time cells in their original positions.
local function text_pen(pen)
    if pen.ch and pen.ch>32 and not pen.top_of_text and not pen.bottom_of_text then
        return {ch=pen.ch,fg=pen.fg,bg=pen.bg,bold=pen.bold}
    end
    return pen
end

-- Native wealth hover geometry still uses the original HUD position. Repaint
-- its complete frame at the new edge and suppress the vacated hover strip.
local function align_wealth(screen,width)
    if not screen.getWindowSize or not screen.getMousePos then return end
    local _,height=screen.getWindowSize()
    local left,row
    local title='Created Wealth:'
    for y=4,7 do
        for x=10,22 do
            local found=true
            for i=1,#title do
                local p=screen.readTile(x+i-1,y)
                if not p or p.ch~=title:byte(i) then found=false;break end
            end
            if found then left,row=x-2,y;break end
        end
        if left then break end
    end
    if not left or left>=20 then return end
    local side=screen.readTile(left,row)
    if not side or not side.tile then return end
    local bottom,right
    for y=row+1,height-1 do
        local corner=screen.readTile(left,y)
        local edge=screen.readTile(left+1,y)
        local next_edge=screen.readTile(left+2,y)
        if corner and corner.tile and corner.tile~=0 and corner.tile~=side.tile and
                edge and edge.tile and edge.tile~=0 and edge.tile~=corner.tile and
                next_edge and next_edge.tile==edge.tile then
            for x=left+2,width-1 do
                local p=screen.readTile(x,y)
                if not p or not p.tile or p.tile==0 then break end
                if p.tile~=edge.tile then right,bottom=x,y;break end
            end
            if right then break end
        end
    end
    local dx=20-left
    if not right or right+dx>=width then return end
    local mx,my=screen.getMousePos()
    local suppress=mx and my and mx<20 and my>=0 and my<4
    local saved={}
    for y=4,bottom do
        saved[y]={}
        for x=left,right do saved[y][x]=screen.readTile(x,y) end
    end
    for y=4,bottom do
        for x=left,right do screen.paintTile({ch=0,tile=0,fg=0,bg=0},x,y) end
        if not suppress then
            for x=left,right do screen.paintTile(text_pen(saved[y][x]),x+dx,y) end
        end
    end
end

function shrink_namebar(screen, width)
    align_wealth(screen,width)
    local left
    for x=13,19 do
        local corner=screen.readTile(x,3)
        local edge=screen.readTile(x+1,3)
        local next_edge=screen.readTile(x+2,3)
        if corner and corner.tile and edge and edge.tile and next_edge and
                corner.tile~=0 and edge.tile~=0 and corner.tile~=edge.tile and
                next_edge.tile==edge.tile then left=x;break end
    end
    if not left then return end
    local sample=screen.readTile(left+2,0)
    if not sample or not sample.tile or sample.tile==0 then return end
    local shift=20-left
    local blank, seen_text, right=0,false,nil
    for x=left+1,math.min(width-1,left+64) do
        local empty=true
        for y=0,2 do
            local pen=screen.readTile(x,y)
            if not pen or pen.tile~=sample.tile then return end
            if pen.ch and pen.ch>32 then empty=false;seen_text=true end
        end
        blank=empty and seen_text and blank+1 or 0
        if blank>=shift+1 then right=x+1;break end
    end
    if not right then return end
    local saved={}
    for y=0,3 do
        saved[y]={}
        for x=left,right-1 do saved[y][x]=screen.readTile(x,y) end
    end
    for y=0,3 do
        for x=left,19 do screen.paintTile({ch=0,fg=0,bg=0,tile=0},x,y) end
        for x=20,right-1 do
            local pen=saved[y][x-shift]
            pen=text_pen(pen)
            screen.paintTile(pen,x,y)
        end
    end
end
