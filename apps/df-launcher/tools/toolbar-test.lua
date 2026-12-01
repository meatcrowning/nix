-- Scratch framebuffer only; never reads or paints the live screen.
local env={}
setmetatable(env,{__index=_G})
assert(loadfile('apps/df-launcher/shims/toolbar.lua','t',env))()
local init={texpos_border_sw=4,texpos_border_interior=9}
local cells={}
local writes=0
local function put(x,y,pen) cells[x*10+y]=pen end
for x=0,79 do for y=0,9 do put(x,y,{tile=0,ch=0,fg=7,bg=0}) end end
for y=0,2 do
    put(16,y,{tile=7,ch=0,fg=7,bg=0})
    for x=17,53 do put(x,y,{tile=9,ch=65+(x%26),fg=7,bg=0}) end
    put(54,y,{tile=8,ch=0,fg=7,bg=0})
end
put(16,3,{tile=4,ch=0,fg=7,bg=0})
for x=17,53 do put(x,3,{tile=5,ch=0,fg=7,bg=0}) end
put(54,3,{tile=6,ch=0,fg=7,bg=0})
local below=cells[20*10+4]
local screen={readTile=function(x,y) return cells[x*10+y] end,
    paintTile=function(pen,x,y) assert(x>=16 and x<54 and y>=0 and y<=3);writes=writes+1;put(x,y,pen) end}
local first_letter=cells[17*10]
env.shrink_namebar(screen,80,init)
assert(cells[20*10].tile==7 and cells[21*10]==first_letter)
assert(cells[20*10+3].tile==4 and cells[54*10+3].tile==6)
assert(cells[53*10].ch==46 and cells[16*10].tile==0)
assert(cells[20*10+4]==below)
local count=writes
env.shrink_namebar(screen,80,init)
assert(writes==count) -- no repeated shifting within a frame
print('Native header shortening, clipping and framebuffer bounds passed')
