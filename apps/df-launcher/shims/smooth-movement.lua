-- Owned by Dwarf Fortress Launcher. Dwarf Walking's native renderer is
-- Windows-only; on Linux, DFHack's own smooth-movement gives the walking.
if dfhack.getOSType() == 'linux' and df.global.gamemode == df.game_mode.DWARF then
    dfhack.run_command('enable', 'smooth-movement')
    dfhack.run_command('smooth-movement', 'flip', 'on')
    dfhack.run_command('smooth-movement', 'zlevel', 'on')
end
