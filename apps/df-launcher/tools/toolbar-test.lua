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
