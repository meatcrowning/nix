# ULNL — Dwarf Fortress launcher

Native Qt Widgets application, packaged by `home/prog/df-launcher.nix`.
C++/Rust changes require a rebuild; `saves.py` runs live source on both hosts.
Use native desktop font sizes for diagnostics. Content panes have no redundant
Saved games, Mods for new worlds, or Launch log headings.

The Steam overlay checkbox defaults off and persists. The direct helper starts
Steam with `-silent` only when enabled. Inject the overlay renderer at the
`capture_game` boundary, never into Steam runtime shells. Book runs the x86
runtime and Steam inside its microVM, with a guest D-Bus session. Steam may
still require a login prompt when credentials are unavailable.

Save sync exchanges complete saves over batch-mode SSH between `top` and
`book` (flake host `air`). Both hosts need the packaged `df-launcher-saves`
helper. Sync runs before launch, after exit, every five minutes while ULNL is
open, and from the user timer while ULNL is closed. Offline failures preserve
local play. The Saves menu exposes manual sync and the save directory.

`saves.py` owns portable/nonportable save detection, content manifests, and
safe staged imports. Transfer only missing content hashes. Never delete saves
or overwrite differing content: import a conflicting copy with a source/hash
suffix. Identical content is deduplicated across directory names. Exclude
`current`, links, and special files. Preserve world.sav timestamps so the newest
progress sorts first. This preserves versions; it does not merge game data.
The shared `~/.local/state/df-launcher/saves.lock` excludes game and sync;
process detection also skips games launched outside ULNL. Do not pass the lock
descriptor to the background Steam client.

Verify with `tools/saves-test.py` and `tools/capture-test.py CAPTURE_BINARY`.
For the GUI's `--check`, use the root offscreen guard, scratch HOME/config/game,
clear inherited Qt plugin paths/platform theme, and select Oxygen explicitly.
Never launch Steam
or DF during automated verification or relaunch the user's launcher.
