-- Scratch native tooltip; never connects to DF or reads the desktop.
local env=setmetatable({}, {__index=_G})
assert(loadfile('apps/df-launcher/shims/hover-details.lua','t',env))()
local cells,out,writes={},{},0
local function put(x,y,tile,ch) cells[x*40+y]={tile=tile,ch=ch or 0,fg=7,bg=0} end
for x=0,79 do for y=0,39 do put(x,y,0) end end
local screen={readTile=function(x,y) return cells[x*40+y] end,
    paintTile=function(pen,x,y)
        assert(pen and x>=0 and x<80 and y>=3 and y<40)
        writes=writes+1
        local rendered={}
        for k,v in pairs(pen) do rendered[k]=v end
        -- DFHack Screen.cpp doSetTile_char: a texture wins over a glyph,
        -- including a lower-layer texture returned by readTile.
        if pen.tile and pen.tile~=0 and not pen.top_of_text and not pen.bottom_of_text then
            rendered.ch=0
        end
        out[x*40+y]=rendered
    end}
local p={tile=55,ch=0,fg=7,bg=0}
local fallback={lt=p,rt=p,lb=p,rb=p,l=p,r=p,t=p,b=p,bg={tile=900,ch=32,fg=7,bg=0}}
-- Environmental details must render before any native tooltip exists.
local cache,drawn=env.render_hover(screen,80,40,nil,nil,{'8 C underground'},1,nil,fallback)
assert(drawn and out[(cache.bounds.left+2)*40+6].ch==56)
-- Capture a modded native tooltip with its own texture IDs and padding.
for y=3,7 do
    put(44,y,1003);put(65,y,1004)
    for x=45,64 do put(x,y,900,32) end
end
for x=45,64 do put(x,3,1005);put(x,7,1000) end
put(44,3,1006);put(65,3,1007);put(44,7,1001);put(65,7,1002)
put(46,4,900,65);put(46,5,900,66)
out={}
cache,drawn=env.render_hover(screen,80,40,46,5,{'8 C underground','Wet grass: sparse'},1,cache,fallback)
assert(drawn and cache.bounds.left==44 and cache.bounds.right==65)
assert(out[46*40+5].ch==65 and out[46*40+6].ch==66)
assert(out[46*40+7].ch==56 and out[46*40+8].ch==87)
assert(out[44*40+10].tile==1001 and out[65*40+10].tile==1002)
-- The same tile retains its native title when native visibility disappears.
out={}
cache,drawn=env.render_hover(screen,80,40,nil,nil,{'8 C underground'},1,cache,fallback)
assert(drawn and out[46*40+5].ch==65 and out[46*40+7].ch==56)
-- A different tile never inherits the previous tile's native description.
out={}
cache,drawn=env.render_hover(screen,80,40,nil,nil,{'9 C underground'},2,cache,fallback)
assert(drawn and out[46*40+5].ch==57)
-- A changed border style may prevent texture matching, but not text or details.
put(46,7,0);put(47,7,0)
cache,drawn=env.render_hover(screen,80,40,46,5,{'9 C underground'},2,cache,fallback)
assert(drawn and cache.names[1]=='A')
local count=writes
cache,drawn=env.render_hover(screen,80,40,nil,nil,{},2,cache,fallback)
assert(not drawn and writes==count)
-- Hide only the native minimap image when it intersects the replacement box.
local gps={dimx=80,dimy=40,screentexpos_anchored={}}
for x=60,79 do for y=0,15 do gps.screentexpos_anchored[x*40+y]=42 end end
gps.screentexpos_anchored[40*40]=99
env.hide_minimap(gps,{left=44,right=65,top=3,bottom=8})
assert(gps.screentexpos_anchored[79*40]==0 and gps.screentexpos_anchored[40*40]==99)
print('Always-on map details, native title retention, tile changes and native-frame fallback passed')

-- A native tooltip grows and shrinks on consecutive frames for the same tile.
-- Every frame supplies a fresh native framebuffer, as DF does before overlays.
local function native_rows(count)
    for x=0,79 do for y=0,39 do put(x,y,0) end end
    for y=3,count+6 do
        put(44,y,1003);put(65,y,1004)
        for x=45,64 do put(x,y,900,32) end
    end
    for x=45,64 do put(x,3,1005);put(x,count+6,1000) end
    put(44,3,1006);put(65,3,1007)
    put(44,count+6,1001);put(65,count+6,1002)
    for y=5,count+4 do put(46,y,900,65) end
end
for _,count in ipairs{20,2,22,1} do
    native_rows(count);out={}
    cache,drawn=env.render_hover(screen,80,40,46,count+4,{'8 C underground'},3,cache,fallback)
    assert(drawn and #cache.names==count)
    assert(cache.bounds.bottom>=count+6) -- no exposed native footer or item rows
    assert(out[46*40+4].ch==0) -- top padding
    assert(out[46*40+5].ch==65)
    assert(out[46*40+(count+5)].ch==56) -- environmental line follows all items
    assert(out[46*40+(cache.bounds.bottom-1)].ch==0) -- bottom padding
end
print('Consecutive tall/short native frames and vertical padding passed')

-- Spatter renaming paints plain text cells over a themed native background.
-- Neither the blank padding nor that texture transition is a frame border.
native_rows(2)
put(46,5,899,65);put(46,6,899,66)
out={}
cache,drawn=env.render_hover(screen,80,40,46,6,{'12 C'},4,cache,fallback)
assert(drawn and cache.bounds.top==3 and cache.bounds.bottom==9)
assert(out[44*40+3].tile==1006 and out[44*40+9].tile==1001)
assert(out[46*40+4].ch==0 and out[46*40+5].ch==65)
assert(out[46*40+6].ch==66 and out[46*40+7].ch==49)
print('Mixed native/spatter backgrounds retain one padding row passed')

-- ASCII mode paints nothing: map glyphs read as native box text.
out,writes={},0
screen.inGraphicsMode=function() return false end
local _,ascii=env.render_hover(screen,80,40,46,6,{'12 C'},5,cache,fallback)
assert(not ascii and writes==0)
screen.inGraphicsMode=nil
print('ASCII mode skips the box passed')
