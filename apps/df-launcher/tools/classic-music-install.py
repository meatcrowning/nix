#!/usr/bin/env python3
"""Install the music marker into a closed DF save's six module vectors.

The mod has no simulation raws. Existing indices and all other save data stay
intact; append its metadata to the same validated vectors ULNL reads. The game
reconstructs object_loader from this saved module list at load time.
"""
import argparse
import fcntl
import os
from pathlib import Path
import re
import shutil
import struct
import sys
import tempfile
import time
import zlib

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from manage import mod_list
from saves import game_running, save_root, folders

MOD = 'ulnl_classic_music'
LEGACY_MOD = 'classic_df_music'  # DF reserves the classic* identifier prefix.
MODULE_PATH = 'data/installed_mods/ulnl_classic_music (1)'


def find_vectors(blob):
    for match in re.finditer(rb'vanilla_[a-z_]{3,64}', blob):
        start = match.start() - 6
        if start < 0:
            continue
        try:
            count = struct.unpack_from('<I', blob, start)[0]
            if not 1 <= count <= 1024:
                continue
            cursor = start
            fields = []
            for field, kind in enumerate(('str', 'int', 'int', 'str', 'str', 'str')):
                assert struct.unpack_from('<I', blob, cursor)[0] == count
                cursor += 4
                values = []
                for _ in range(count):
                    if kind == 'int':
                        value = struct.unpack_from('<I', blob, cursor)[0]
                        cursor += 4
                    else:
                        length = struct.unpack_from('<H', blob, cursor)[0]
                        cursor += 2
                        assert (length > 0 or field == 5) and length <= 4096 and cursor + length <= len(blob)
                        value = bytes(blob[cursor:cursor+length]).decode('utf-8')
                        assert all(ord(c) >= 32 for c in value)
                        cursor += length
                    values.append(value)
                fields.append(values)
            assert len(set(fields[0])) == count
            assert all(p.startswith(('data/vanilla/', 'data/installed_mods/', 'mods/', 'data/mods/'))
                       for p in fields[3])
            return start, cursor, fields
        except (AssertionError, ValueError, UnicodeError, struct.error):
            continue
    return None


def encode(fields):
    result = bytearray()
    for kind, values in zip(('str', 'int', 'int', 'str', 'str', 'str'), fields):
        result.extend(struct.pack('<I', len(values)))
        for value in values:
            if kind == 'int':
                result.extend(struct.pack('<I', value))
            else:
                raw = value.encode('utf-8')
                result.extend(struct.pack('<H', len(raw)) + raw)
    return bytes(result)


def inject(source, target):
    """Rewrite only prefix chunks through the module vectors; copy the rest."""
    with source.open('rb') as src, target.open('wb') as dst:
        header = src.read(8)
        if len(header) != 8 or struct.unpack('<II', header) not in ((3600, 1), (3602, 1)):
            raise RuntimeError('Unsupported compressed save version.')
        dst.write(header)
        blob = bytearray()
        for _ in range(4000):
            size = src.read(4)
            if len(size) != 4:
                raise RuntimeError('Module vectors not found.')
            length = struct.unpack('<I', size)[0]
            if not 0 < length <= 1024 * 1024:
                raise RuntimeError('Invalid compressed save chunk.')
            raw = src.read(length)
            decoder = zlib.decompressobj()
            block = decoder.decompress(raw, 65537)
            if not decoder.eof or decoder.unused_data or len(block) > 65536:
                raise RuntimeError('Invalid compressed save chunk.')
            blob.extend(block)
            if len(blob) > 64 * 1024 * 1024:
                raise RuntimeError('Module vectors are outside the supported prefix.')
            # Avoid repeatedly scanning the full prefix while allowing vectors
            # to span chunks. The supported metadata fits within 64 KiB.
            offset = max(0, len(blob) - len(block) - 65536)
            found = find_vectors(blob[offset:])
            if not found:
                continue
            start, end, fields = found
            if MOD in fields[0]:
                raise RuntimeError('Classic DF Music is already present.')
            if LEGACY_MOD in fields[0]:
                index = fields[0].index(LEGACY_MOD)
                fields[0][index] = MOD
                fields[3][index] = MODULE_PATH
            else:
                for values, value in zip(fields, (MOD, 1, 1, MODULE_PATH, 'Classic DF Music', '1.0')):
                    values.append(value)
            blob[offset+start:offset+end] = encode(fields)
            for i in range(0, len(blob), 20000):
                compressed = zlib.compress(blob[i:i+20000])
                dst.write(struct.pack('<I', len(compressed)))
                dst.write(compressed)
            shutil.copyfileobj(src, dst)
            dst.flush()
            os.fsync(dst.fileno())
            break
        else:
            raise RuntimeError('Module vectors not found.')
    before, after = mod_list(source), mod_list(target)
    expected = [dict(entry) for entry in before]
    legacy = next((entry for entry in expected if entry['id'] == LEGACY_MOD), None)
    if legacy:
        legacy['id'] = MOD
    else:
        expected.append(dict(id=MOD, name='Classic DF Music', version=1, vanilla=False))
    if after != expected:
        raise RuntimeError('Save module validation failed.')


def install(save, backups):
    if save.is_symlink() or save.name == 'current' or not (save / 'world.sav').is_file():
        raise RuntimeError('Choose a complete, closed save.')
    if any(entry['id'] == MOD for entry in mod_list(save / 'world.sav')):
        print('Already installed:', save.name)
        return
    backup = backups / ('classic-music-' + save.name + '-' + str(time.time_ns()))
    if backup.exists():
        raise RuntimeError('Backup already exists; refusing to overwrite it: ' + str(backup))
    backups.mkdir(parents=True, exist_ok=True)
    shutil.copytree(save, backup, symlinks=True)
    fd, name = tempfile.mkstemp(prefix='.classic-music-', dir=save)
    os.close(fd)
    temporary = Path(name)
    source = save / 'world.sav'
    original = source.stat()
    try:
        inject(source, temporary)
        if source.stat().st_mtime_ns != original.st_mtime_ns or game_running():
            raise RuntimeError('Save changed or game started; installation aborted.')
        os.chmod(temporary, original.st_mode & 0o777)
        # Adding metadata must not make an older game look more recently played.
        os.utime(temporary, ns=(original.st_atime_ns, original.st_mtime_ns))
        temporary.replace(source)
    finally:
        temporary.unlink(missing_ok=True)
    print('Installed into:', save.name)
    print('Full backup:', backup)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--save', type=Path, help='defaults to newest world.sav, excluding current')
    args = parser.parse_args()
    state = Path.home() / '.local/state/df-launcher'
    state.mkdir(parents=True, exist_ok=True)
    with (state / 'saves.lock').open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if game_running():
            raise RuntimeError('Close Dwarf Fortress before installing.')
        save = args.save or max(folders(save_root()), key=lambda p: (p / 'world.sav').stat().st_mtime_ns)
        install(save, state / 'backups')
