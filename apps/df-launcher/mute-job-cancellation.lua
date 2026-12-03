-- Mute the six Audible Alerts events that share the cancellation chime.
if not dfhack.isMapLoaded() then return end

local muted = {}
for _, name in ipairs({
    'CANCEL_JOB',
    'CONSTRUCTION_SUSPENDED',
    'LINKAGE_SUSPENDED',
    'NOTHING_TO_CATCH_IN_WATER',
    'UNABLE_TO_COMPLETE_BUILDING',
    'JOBS_REMOVED_FROM_UNPOWERED_BUILDING',
}) do
    local announcement = df.announcement_type[name]
    if announcement ~= nil then muted[announcement] = true end
end

local removed, remaining = 0, 0
for _, sound in ipairs(df.global.world.raws.sound.sound) do
    if sound.token == 'JOB_CANCEL' then
        local announcements = sound.announcement
        for i = #announcements - 1, 0, -1 do
            if muted[announcements[i]] then
                announcements:erase(i)
                removed = removed + 1
            end
        end
        remaining = remaining + #announcements
    end
end
print(('Job-cancellation sound: removed %d mapping(s), preserved %d other mappings in JOB_CANCEL')
    :format(removed, remaining))
