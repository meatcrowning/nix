"""Scratch-only save actions, mod vectors and DF preferences; no live game IPC."""
import contextlib
import io
import json
import os
from pathlib import Path
import struct
import sys
import tempfile
import zlib
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import manage
import saves

with tempfile.TemporaryDirectory(prefix='ulnl-manage-') as temporary:
    root = Path(temporary)
    os.environ.update(HOME=str(root), XDG_DATA_HOME=str(root / 'data'), DF_STEAM_GAME_DIR=str(root / 'game'))
    saves.game_running = lambda: False  # All operations below target this scratch home.
    saves.socket.gethostname = lambda: 'top'
    save = saves.save_root() / 'region1'
    save.mkdir(parents=True)
    (save / 'world.sav').write_bytes(b'test save')
    def run(*arguments, data=None):
        sys.argv = ['saves.py', *arguments]
        sys.stdin = io.StringIO(json.dumps(data))
        with contextlib.redirect_stdout(io.StringIO()):
            saves.main()
    run('backup', 'region1')
    assert list((root / '.local/state/df-launcher/backups').glob('*/region1/world.sav'))
    run('rename', 'region1', 'My fortress')
    save = saves.save_root() / 'My fortress'
    identity = saves.digest(save)
    archive = io.BytesIO()
    saves.export(saves.save_root(), archive)
    run('delete', 'My fortress')
    assert not save.exists() and identity in saves.ignored()
    archive.seek(0)
    assert saves.receive(saves.save_root(), archive, 'book') == 0
    trash = next((root / '.local/state/df-launcher/trash').glob('*/My fortress'))
    run('restore', str(trash))
    assert save.exists() and identity not in saves.ignored()
    try:
        run('rename', 'My fortress', '../escape')
    except RuntimeError:
        pass
    else:
        raise AssertionError('unsafe rename accepted')
    saves.game_running = lambda: True
    try:
        run('delete', 'My fortress')
    except RuntimeError:
        assert save.exists()
    else:
        raise AssertionError('running-game guard failed')
    saves.game_running = lambda: False

    defaults = root / 'game/data/init'
    defaults.mkdir(parents=True)
    (defaults / 'init_default.txt').write_bytes(b'# Keep comments\r\n[FPS_CAP:100]\r\n[UNKNOWN:keep]\r\n[SOUND:YES]\r\n')
    (defaults / 'd_init_default.txt').write_text('[AUTOSAVE:SEMIANNUAL]\n[POPULATION_CAP:200]\n')
    run('options', data={'FPS_CAP': '75', 'SOUND': 'NO', 'AUTOSAVE': 'SEASONAL'})
    prefs = manage.preferences(root / 'game')
    assert b'[FPS_CAP:75]\r\n[UNKNOWN:keep]' in (prefs / 'init.txt').read_bytes()
    assert '[AUTOSAVE:SEASONAL]' in (prefs / 'd_init.txt').read_text()
    assert list((root / '.local/state/df-launcher/backups').glob('prefs-*/init.txt'))
    before = (prefs / 'init.txt').read_bytes()
    try:
        run('options', data={'FPS_CAP': '-1'})
    except RuntimeError:
        assert (prefs / 'init.txt').read_bytes() == before
    else:
        raise AssertionError('invalid option was written')

    def strings(values):
        return struct.pack('<I', len(values)) + b''.join(struct.pack('<H', len(v)) + v for v in values)
    vectors = strings([b'vanilla_creatures', b'example_mod'])
    vectors += struct.pack('<III', 2, 5317, 10) + struct.pack('<III', 2, 5315, 1)
    vectors += strings([b'data/vanilla/vanilla_creatures/', b'data/installed_mods/example_mod (10)/'])
    vectors += strings([b'Vanilla Creatures', b'Example Mod'])
    data = b'x' * 19980 + vectors
    world = root / 'mods.sav'
    world.write_bytes(struct.pack('<II', 3602, 1) + b''.join(
        struct.pack('<I', len(block)) + block
        for block in [zlib.compress(data[:20000]), zlib.compress(data[20000:])]))
    modules = manage.mod_list(world)
    assert [m['name'] for m in modules] == ['Vanilla Creatures', 'Example Mod']
    assert modules[0]['vanilla'] and not modules[1]['vanilla']
    world.write_bytes(b'invalid')
    try:
        manage.mod_list(world)
    except RuntimeError:
        pass
    else:
        raise AssertionError('invalid save was accepted')
print('trash/restore, no resurrection, rename, backup, game guard, options and mod vectors passed')
