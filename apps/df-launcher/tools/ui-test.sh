#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/../../.." && pwd)
export QT_QPA_PLATFORM=offscreen
unset DISPLAY WAYLAND_DISPLAY QT_PLUGIN_PATH
source "$root/tools/lib/session-guard.sh"
sg_require_offscreen
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export DF_UI_TEST_HOME="$scratch" DF_UI_TEST_ROOT="$root" DF_UI_TEST_PYTHON
DF_UI_TEST_PYTHON=$(command -v python3)
mkdir -p "$scratch/bin"
cat > "$scratch/bin/df-launcher-saves" <<'HELPER'
#!/bin/sh
if [ "$1" = sync ]; then
    if [ -f "$DF_UI_TEST_HOME/hold-sync" ]; then exec sleep 30; fi
    echo 'Saves synced.'
    exit 0
fi
exec "$DF_UI_TEST_PYTHON" -B "$DF_UI_TEST_ROOT/apps/df-launcher/saves.py" "$@"
HELPER
chmod 700 "$scratch/bin/df-launcher-saves"
python3 -B - <<'PY'
import json,os,struct,time,zlib
from pathlib import Path
root=Path(os.environ['DF_UI_TEST_HOME'])
folder=root/'data/Bay 12 Games/Dwarf Fortress/save/region1'
folder.mkdir(parents=True)
def strings(values):
    return struct.pack('<I',len(values))+b''.join(struct.pack('<H',len(v))+v for v in values)
def text(value):
    return struct.pack('<H',len(value))+value
blob=bytes(166)+text(b'Test Fortress')+text(b'Test native world')
blob+=struct.pack('<i',250)+b'identity'+text(b'Test World')+text(b'Timeline')+struct.pack('<ii',250,268800)
blob+=strings([b'vanilla_creatures',b'example_mod'])
blob+=struct.pack('<III',2,5317,10)+struct.pack('<III',2,5315,1)
blob+=strings([b'data/vanilla/vanilla_creatures/',b'data/installed_mods/example_mod (10)/'])
blob+=strings([b'Vanilla Creatures',b'Example Mod'])
blob=zlib.compress(blob)
world=folder/'world.sav'
world.write_bytes(struct.pack('<III',3602,1,len(blob))+blob)
seconds=int(time.time())-7200
os.utime(world,(seconds,seconds))
(folder/'.ulnl-origin').write_text(json.dumps({'host':'book','world_mtime_ms':seconds*1000,'world_size':world.stat().st_size}))
for folder_name, native, title, identity, ticks in [
    ('region2', b'New native world', b'New World', b'newident', -1),
    ('region3', b'Test native world', b'Test World', b'identity', 268800),
]:
    entry=folder.parent/folder_name
    entry.mkdir()
    meta=bytes(218)+text(native)+identity+text(title)+text(b'Timeline')+struct.pack('<ii',250,ticks)
    meta=zlib.compress(meta)
    data=entry/'world.dat'
    data.write_bytes(struct.pack('<III',3602,1,len(meta))+meta)
    os.utime(data,(seconds-60,seconds-60))
defaults=root/'game/data/init'
defaults.mkdir(parents=True)
(defaults/'init_default.txt').write_text('[FPS_CAP:100]\n[SOUND:YES]\n[MASTER_VOLUME:128]\n[MUSIC_VOLUME:64]\n[AMBIENCE_VOLUME:32]\n[SFX_VOLUME:255]\n[UI_VOLUME:0]\n')
(defaults/'d_init_default.txt').write_text('[AUTOSAVE:SEMIANNUAL]\n')
for folder, data in [('data/vanilla/vanilla_creatures', '[ID:vanilla_creatures]\n[NAME:Vanilla Creatures]\n[NUMERIC_VERSION:5317]'),
                     ('mods/example_mod', '[ID:example_mod]\n[NAME:Example Mod]\n[NUMERIC_VERSION:10]\n[STEAM_FILE_ID:123456789]')]:
    info=root/'game'/folder/'info.txt'
    info.parent.mkdir(parents=True,exist_ok=True)
    info.write_text(data)
PY
for pass in 1 2; do
env DF_UI_TEST_PASS="$pass" HOME="$scratch" XDG_CONFIG_HOME="$scratch/config" XDG_DATA_HOME="$scratch/data" \
    DF_STEAM_GAME_DIR="$scratch/game" PATH="$scratch/bin:$PATH" \
    QT_QPA_PLATFORMTHEME= QT_STYLE_OVERRIDE=oxygen "$1"
done
