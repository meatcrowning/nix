-- Keep Audible Alerts' other sounds and the cancellation announcements.
if not dfhack.isMapLoaded() then return end

local removed, remaining = 0, 0
for _, sound in ipairs(df.global.world.raws.sound.sound) do
    if sound.token == 'JOB_CANCEL' then
        local announcements = sound.announcement
        for i = #announcements - 1, 0, -1 do
            if announcements[i] == df.announcement_type.CANCEL_JOB then
                announcements:erase(i)
                removed = removed + 1
            end
        end
        remaining = remaining + #announcements
    end
end
print(('Job-cancellation sound: removed %d mapping(s), preserved %d other mappings in JOB_CANCEL')
    :format(removed, remaining))
