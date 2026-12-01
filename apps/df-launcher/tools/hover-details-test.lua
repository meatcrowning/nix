-- Scratch native tooltip; never connects to DF or reads the desktop.
local env=setmetatable({}, {__index=_G})
assert(loadfile('apps/df-launcher/shims/hover-details.lua','t',env))()
local cells,writes={},0
local function put(x,y,tile,ch) cells[x*40+y]={tile=tile,ch=ch or 0,fg=7,bg=0} end
for x=0,79 do for y=0,39 do put(x,y,0) end end
for y=3,7 do
    put(44,y,1003);put(65,y,1004)
    for x=45,64 do put(x,y,900,32) end
end
for x=45,64 do put(x,7,1000) end
put(44,7,1001);put(65,7,1002)
put(46,4,900,65);put(46,5,900,66)
local original=cells[46*40+5]
local screen={readTile=function(x,y) return cells[x*40+y] end,
    paintTile=function(pen,x,y)
        assert(x>=44 and x<=65 and y>=6 and y<40)
        writes=writes+1;cells[x*40+y]=pen
    end}
assert(env.extend_hover(screen,80,40,46,5,{'8 C underground','Wet grass: sparse'}))
assert(cells[46*40+5]==original)
assert(cells[46*40+6].ch==56 and cells[46*40+7].ch==87)
assert(cells[44*40+9].tile==1001 and cells[65*40+9].tile==1002)
local count=writes
assert(not env.extend_hover(screen,80,40,nil,nil,{'8 C underground'}))
assert(not env.extend_hover(screen,80,40,55,5,{'8 C underground'})) -- centered minimap text isn't a tooltip
assert(writes==count)
print('Native tooltip extension, adjacent details, inherited frame and false-positive rejection passed')
