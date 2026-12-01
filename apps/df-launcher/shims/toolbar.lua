--@ module = true
-- Preserve the native fortress-name paint, shortening its left edge to leave
-- room for four toolbar buttons. No controls or input regions live in this box.
function shrink_namebar(screen, width, init, graphics)
    local corners={[init.texpos_border_sw]=true}
    if graphics then
        for style=0,3 do for row=0,2 do
            corners[graphics.texpos_border_bottom_left[style][row]]=true
        end end
    end
    corners[0]=nil
    local left, right
    for x=13,19 do
        local pen=screen.readTile(x,3)
        if pen and corners[pen.tile] then left=x;break end
    end
    if not left or left>=20 then return end
    local bottom=screen.readTile(left+1,3)
    if not bottom or not bottom.tile or bottom.tile==0 then return end
    for x=left+2,width-1 do
        local pen=screen.readTile(x,3)
        if not pen or pen.tile~=bottom.tile then right=x;break end
    end
    if not right or right<28 then return end
    -- Only the text-only name box is eligible. Leave other HUD boxes and
    -- textured controls in their native positions if a future layout changes.
    for y=0,2 do for x=left+1,right-1 do
        local pen=screen.readTile(x,y)
        if not pen or (pen.tile~=0 and pen.tile~=init.texpos_border_interior) then return end
    end end
    local shift=20-left
    local saved={}
    for y=0,3 do
        saved[y]={}
        for x=left,right-1 do saved[y][x]=screen.readTile(x,y) end
    end
    for y=0,3 do
        for x=left,19 do screen.paintTile({ch=0,fg=0,bg=0,tile=0},x,y) end
        for x=20,right-1 do screen.paintTile(saved[y][x-shift],x,y) end
        -- Preserve an honest indication when a long name no longer fits.
        if y<3 then
            local clipped=false
            for x=right-shift,right-1 do
                local ch=saved[y][x] and saved[y][x].ch or 0
                if ch~=0 and ch~=32 then clipped=true end
            end
            if clipped then
                for x=right-3,right-1 do
                    local original=saved[y][x-shift]
                    screen.paintTile({ch=46,fg=original.fg,bg=original.bg,tile=init.texpos_border_interior},x,y)
                end
            end
        end
    end
end
