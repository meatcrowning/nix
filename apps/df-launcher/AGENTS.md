# ULNL — Dwarf Fortress launcher

Native Qt Widgets application, packaged by `home/prog/df-launcher.nix`.
C++/Rust changes require a rebuild; `saves.py` runs live source on both hosts.
Use native desktop font sizes for diagnostics. The application-wide PaneStyle
removes focus paint flags and focus rectangles while preserving native control
types, selection, hover feedback, and keyboard focus policies. Scroll areas are
frameless so Oxygen cannot install separate glowing pane decorations. Content
panes have no redundant Saved games, Mods for new worlds, or Launch log headings.
Date displays the saved Dwarf Fortress month and year when the supported calendar
header is available. Last saved is a live relative time; its tooltip holds the absolute timestamp. The unlabelled host
column displays only `top` or `air`, using `.ulnl-origin` and falling back to the
local host for untagged saves. Column visibility persists and is controlled by
the Columns menu or header context menu. Header sections use Interactive resizing
and persist their widths in `saveColumns`; do not auto-size them on refresh.
World expansion persists by world identity in `worldExpansion`, across refreshes
and launches. Volume controls use native sliders with the original 0–255 range.

The Steam overlay checkbox defaults off and persists. Enabled launches use
`steam -silent -applaunch 975370`; Steam must own the game process for presence
and playtime. Both hosts' DF launch options wrap `%command%` with
`~/.local/share/df-launcher/capture`. The appended `--ulnl-run` argument connects
that capture process to ULNL's existing run directory across the Steam client's
environment boundary. Strip the argument before running DF. `steam-started` and
`steam-exit-code` acknowledge dispatch/completion; the waiting launch helper owns
the save lock. Requested saves and mod/world profiles belong to the same run.
Preserve Steam's own overlay preload; strip it only in the explicitly direct,
Steam-free branch. Book runs Steam inside its microVM with a guest D-Bus session.
Steam may still require a login prompt when credentials are unavailable.

DF copies Workshop downloads into its mods folder only beside a running Steam
client. Before every launch `workshop.py` compares the installed items'
`timeupdated` with Steam's public GetPublishedFileDetails API, lets a silent
client download newer items (shutting down a client it started unless the
overlay launch keeps it), and copies missing versions into `mods/<id> (<NUMERIC_VERSION>)`.
Network, Steam and copy failures are reported and the launch continues.

Save sync exchanges complete saves over batch-mode SSH between `top` and
`book` (flake host `air`). Both hosts need the packaged `df-launcher-saves`
helper. Sync runs before launch, after exit, every five minutes while ULNL is
open, and from the user timer while ULNL is closed. Offline failures preserve
local play. Save context menus expose launch, folder, backup, rename, local
trash, collapse/expand, sync, restore, and column controls. Mutations share the
save lock and reject a running game. Delete moves a local copy into
`~/.local/state/df-launcher/trash`; ignored content hashes are advertised as
known so sync cannot re-import it. Restore clears that local exclusion. Peer
copies are retained. Backups live beside trash, outside the synchronized tree.

The right save pane reads actual enabled module vectors, including vanilla,
through `manage.py`. Only supported compressed save versions and validated
parallel vectors are accepted; missing/unknown metadata is reported honestly.
Inspection runs in a separate process and cancels stale selection requests.
Existing Worlds opens on a world summary, with saves nested beneath each world.
Generated and retired `world.dat` entries are indexed locally and matched to
`world.sav` entries by the native name and both world IDs when readable.
Only a world without saves and with an unset `world.dat` calendar tick is
labelled Unplayed. The world launch button opens the game's own Start Playing
flow. World summaries describe locally indexed data only.
One shared Workshop button sits in the bottom launch row, immediately left of
the Steam overlay checkbox, and follows the active tab's mod selection. Resolve
numeric STEAM_FILE_ID metadata (or the Workshop directory ID), prefer the
matching saved version, and disable links when there is no page. Game options
list all locally installed modules, including vanilla, separately from new-world
mod selection. World details replace the save mod list until a save is selected.
Game options also use `manage.py`: expose supported keys from the current/default
init files, apply only changed controls, preserve unrelated preferences, and
back up files before replacement. The Apply tooltip explains next-launch
application and backups; keep that standing notice out of the form.

`mute-job-cancellation.lua` removes the six announcement mappings that share
Audible Alerts' JOB_CANCEL chime. Capture installs it and its on-map-load init
independently of the ambience switch on both hosts. Keep the announcements
and other sound mappings intact.

`classic-music/` is the selectable `ulnl_classic_music` module, with no simulation
raws. `classic-music.lua` classifies native screen chains and enables playback
only for worlds containing that module (or the selected new-world profile).
Capture installs the observer and a run-local state path. `classic-music.c`
streams DF's bundled original tracks through the native Music/Songs bus and
suppresses modern songs and cards. Its scheduling hooks and pause-menu Song IDs
are gated to the verified DF 53.17 Linux ELF build ID. It uses no game object
offsets. Unsupported builds retain stock audio. `classic*` is a reserved mod ID
prefix; the installer migrates the old rejected ID without changing progress.
Both hosts execute the x86 build. `tools/classic-music-install.py` takes the
save lock, rejects running games, backs up a closed save, and appends only the
six validated saved module vectors; it preserves world.sav's timestamp.
Verify with `tools/classic-music-save-test.py [WORLD_SAV]` (scratch output),
`lua tools/classic-music-test.lua classic-music.lua SCRATCH_STATE`, and the C
harness `tools/classic-music-test.c`. The C harness takes the real core/studio
FMOD library paths and a scratch state path; run in a scratch working directory
with `data/sound` linked to DF's sound directory. It selects and verifies
FMOD_OUTPUTTYPE_NOSOUND before initialization, testing streams, bus gains and
teardown against the shipped banks. Never use the game or audible output as a test.

`saves.py` owns portable/nonportable save detection, content manifests, and
safe staged imports. `.ulnl-origin` records host, content digest and world.sav
mtime/size; exclude it from content hashes. Changed content acquires the local
host as its origin. The `ulnl-saves-v2:` manifest prefix prevents exchanges with
older helpers that count origin metadata as save content. Transfer only missing
content hashes. Background sync never deletes saves
or overwrites differing content: import a conflicting copy with a source/hash
suffix. Identical content is deduplicated across directory names. Exclude
`current`, links, and special files. Preserve world.sav timestamps so the newest
progress sorts first. This preserves versions; it does not merge game data.
The shared `~/.local/state/df-launcher/saves.lock` excludes game and sync;
process detection also skips games launched outside ULNL. Do not pass the lock
descriptor to the background Steam client.

Verify with `tools/manage-test.py`, `tools/saves-test.py`, `tools/workshop-test.py`, `tools/capture-test.py CAPTURE_BINARY`, and
`tools/steam-launch-test.py CAPTURE_BINARY GENERATED_DIRECT_GAME_SCRIPT`. The
last harness replaces Steam with a scratch executable and refuses to run if
that replacement fails.
Run `lua tools/load-save-test.lua load-save.lua` for clamped title-card selection.
Run `lua tools/mod-profile-test.lua mod-profile.lua` with Lua 5.3+ for profile
ID resolution; it mocks DFHack and never connects to the game.
For the GUI's `--check`, use the root offscreen guard, scratch HOME/config/game,
clear inherited Qt plugin paths/platform theme, and select Oxygen explicitly.
Never launch Steam
or DF during automated verification or relaunch the user's launcher.

`tools/ui-test.cpp` includes the actual app; `tools/ui-test.sh UI_TEST_BINARY`
runs its menu, column-persistence, world, Workshop, mod-pane and options assertions
offscreen with a scratch
home and a stubbed sync command. Workshop URI checks must use a process-local
URL handler and never fall through to Steam. Never run this harness without
that wrapper.

`shims/ui-policy.lua` loads Workshop scripts without editing their files. It owns
DwarfTalk's pause-aware first-turn bubbles and native text frame. Use the
Workshop duration setting when available and four seconds on earlier versions.
Each conversation has an independent expiry and renderer; the batch claims the
graphics top layer once and releases expired or disabled renderers' atlases.
`detailed_weather.tile_info` owns the combined tile-details box. Its plain-map
and hovered-tile gates control visibility independently of the native tooltip:
show environmental lines immediately, retaining native names/style for the same
tile when available. Missing native frame detection must never suppress details.
In ASCII mode the box is not drawn: map glyphs read as native box text.
The old `tile_panel` is no longer registered. Read native tooltip geometry and
text every frame, including tall item lists;
environmental computation retains the mod's refresh cadence. Keep a blank row
above and below the combined text. The combined box replaces
an overlapping native minimap image, as DF's own tooltip does. The toolbar order is
announcements, DFHack, DwarfTalk, Herald; versioned positions migrate old slots.
`shims/toolbar.lua` detects the rendered frame's texture pattern, shifts only
its left edge and fortress-name text, and preserves all other HUD cells.
The journal saves its frame to DwarfTalk settings on close and restores it
through the existing screen-bounds clamp. Lazy module environments defer
active-world script loads until overlay discovery after the world paths exist. Preserve Workshop source
identity for auto-start checks and both pause callbacks for speech lifetime.
Capture installs the wrappers on both hosts at next launch. Verify with
`lua apps/df-launcher/tools/ui-policy-test.lua WORKSHOP_CONTENT_975370` from the
repository root; `lua apps/df-launcher/tools/toolbar-test.lua` checks header
painting against a scratch framebuffer;
`lua apps/df-launcher/tools/hover-details-test.lua` verifies rendering before native
tooltip appearance, same-tile name retention, tile changes and bounds. Workshop source changes
that invalidate a replacement fail explicitly rather than silently dropping it.
