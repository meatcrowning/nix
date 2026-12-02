--@ module = true

function patch(source, replace)
    -- Invalidate the 100 ms plain-map cache without consuming input.
    source = replace(source, 'local function plain_map()',
        'local function forget_plain_map() plain_map_until = 0 end\nlocal function plain_map()')
    return replace(source, '-- STAGE TIMING:', [[function TileInfoOverlay:onInput()
    forget_plain_map()
    return false
end

-- STAGE TIMING:]])
end
