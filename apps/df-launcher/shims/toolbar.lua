--@ module = true
-- The native HUD is one shared frame, including controls. Shorten only its
-- left edge and shift the name into the following blank columns; leave all
-- population, stocks and time cells in their original positions.
function shrink_namebar(screen, width)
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
            -- readTile includes the lower background texture. Passing it back
            -- to paintTile suppresses ordinary text in graphics mode.
            if pen.ch and pen.ch>32 and not pen.top_of_text and not pen.bottom_of_text then
                pen={ch=pen.ch,fg=pen.fg,bg=pen.bg,bold=pen.bold}
            end
            screen.paintTile(pen,x,y)
        end
    end
end
