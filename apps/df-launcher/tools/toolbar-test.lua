-- Scratch framebuffer only; native-mod texture IDs deliberately differ from init.
local env=setmetatable({}, {__index=_G})
assert(loadfile('apps/df-launcher/shims/toolbar.lua','t',env))()
local cells,writes={},0
local function put(x,y,pen) cells[x*10+y]=pen end
for x=0,79 do for y=0,9 do put(x,y,{tile=0,ch=0,fg=7,bg=0}) end end
for y=0,2 do
    put(16,y,{tile=76746,ch=0,fg=7,bg=0})
    for x=17,78 do put(x,y,{tile=76685,ch=0,fg=7,bg=0}) end
    for x=18,29 do put(x,y,{tile=76685,ch=65+(x%26),fg=7,bg=0}) end
end
put(38,0,{tile=76685,ch=80,fg=7,bg=0}) -- population, in the same shared HUD frame
put(42,1,{tile=123456,ch=0,fg=7,bg=0}) -- textured control: must never move
put(16,3,{tile=76748,ch=0,fg=7,bg=0})
for x=17,78 do put(x,3,{tile=76749,ch=0,fg=7,bg=0}) end
local population,control=cells[38*10],cells[42*10+1]
local first_letter,last_letter=cells[18*10],cells[29*10]
local screen={readTile=function(x,y) return cells[x*10+y] end,
    paintTile=function(pen,x,y)
        assert(x>=16 and x<35 and y>=0 and y<=3)
        writes=writes+1
        local rendered={}
        for k,v in pairs(pen) do rendered[k]=v end
        if pen.tile and pen.tile~=0 and not pen.top_of_text and not pen.bottom_of_text then
            rendered.ch=0
        end
        put(x,y,rendered)
    end}
env.shrink_namebar(screen,80)
assert(cells[20*10].tile==76746 and cells[22*10].ch==first_letter.ch and cells[33*10].ch==last_letter.ch)
for y=0,2 do
    for x=22,33 do assert(cells[x*10+y].ch==65+((x-4)%26)) end
end
assert(cells[20*10+3].tile==76748 and cells[16*10].tile==0)
assert(cells[38*10]==population and cells[42*10+1]==control)
local count=writes
env.shrink_namebar(screen,80);assert(writes==count)
print('Modded native header shortening and unchanged HUD controls passed')

-- Wealth tooltip follows the new HUD edge and ignores Herald's hover strip.
local grid={}
local function set(x,y,p) grid[x*40+y]=p end
local function wealth()
    grid={}
    for x=0,79 do for y=0,39 do set(x,y,{tile=0,ch=0}) end end
    for y=4,17 do
        set(12,y,{tile=100,ch=0});set(52,y,{tile=101,ch=0})
        for x=13,51 do set(x,y,{tile=900,ch=0}) end
    end
    local title='Created Wealth:'
    for i=1,#title do set(13+i,5,{tile=900,ch=title:byte(i),fg=7,bg=0}) end
    set(12,18,{tile=102,ch=0});set(52,18,{tile=103,ch=0})
    for x=13,51 do set(x,18,{tile=104,ch=0}) end
end
local mx=22
local tooltip={getWindowSize=function() return 80,40 end,
    getMousePos=function() return mx,1 end,
    readTile=function(x,y) return grid[x*40+y] end,
    paintTile=function(p,x,y) set(x,y,p) end}
wealth();env.shrink_namebar(tooltip,80)
assert(grid[20*40+5].tile==100 and grid[22*40+5].ch==67)
assert(grid[60*40+18].tile==103 and grid[12*40+5].tile==0)
mx=18;wealth();env.shrink_namebar(tooltip,80)
for x=12,60 do for y=4,18 do assert(grid[x*40+y].tile==0) end end
print('Wealth frame alignment and Herald hover exclusion passed')
