-- Lua 5.3+; exercises the actual profile callback without DF or desktop IPC.
local source = assert(arg[1])
local function vector(values)
    function values:erase(index) table.remove(self, index + 1) end
    function values:insert(_, value) self[#self + 1] = value end
    return values
end
for _, case in ipairs({'rewritten', 'exact', 'missing', 'ambiguous'}) do
    local requested = case == 'exact' and 'books' or 'Real Book/Scroll Content!'
    local base = {id={}, numeric_version={}, src_dir={}, mod_header={}}
    local function add(id, version, dir)
        table.insert(base.id, {value=id})
        table.insert(base.numeric_version, version)
        table.insert(base.src_dir, dir)
        table.insert(base.mod_header, {dependencies={}, dependency_type={}, conflicts={}})
    end
    add('vanilla', 1, 'data/vanilla/vanilla')
    add('books', 1, 'mods/books-old')
    add('books', 2, 'mods/books')
    if case == 'ambiguous' then add('other', 1, 'mods/other') end
    local active, available = {}, {}
    for key, values in pairs(base) do
        active[key] = vector({values[1]})
        available[key] = vector({})
    end
    local screen, timers, messages = {}, {}, {}
    package.loaded.json = {decode_file=function() return {mods={requested}} end}
    package.loaded.gui = {}
    package.loaded['script-manager'] = {get_mod_info_metadata=function(dir)
        -- Exercise the nonportable base-directory fallback too.
        if case ~= 'missing' and dir:match('^/base/mods/') then
            return {ID='Real Book/Scroll Content!'}
        end
    end}
    os.getenv = function(key) assert(key == 'DF_LAUNCHER_MOD_PROFILE'); return 'test-profile' end
    -- Keep report output in memory.
    io.open = function() return nil end
    df = {viewscreen_new_regionst={}}
    SC_VIEWSCREEN_CHANGED = 1
    dfhack = {onStateChange={}, filesystem={getBaseDir=function() return '/base/' end},
        println=function(message) messages[#messages+1] = message end,
        gui={getViewscreenByType=function() return screen end},
        timeout=function(_, _, callback) timers[#timers+1] = callback end}
    reqscript = function(name)
        assert(name == 'gui/mod-manager')
        return {get_modlist_fields=function(kind)
            return ({base_available=base, object_load_order=active, available=available})[kind]
        end}
    end
    assert(loadfile(source))()
    dfhack.onStateChange.df_launcher_mod_profile(SC_VIEWSCREEN_CHANGED)
    assert(#timers == 1)
    timers[1]()
    if case == 'missing' or case == 'ambiguous' then
        assert(messages[1]:match('Could not apply launcher mods:'), table.concat(messages))
        assert(#active.id == 1) -- Failed resolution must not replace the vectors.
    else
        assert(messages[1] == 'World mod load order: vanilla, books', table.concat(messages))
        assert(#active.id == 2 and active.id[2].value == 'books')
        assert(active.numeric_version[2] == 2)
        assert(#available.id == 0)
    end
end
print('mod profile ID resolution passed')
