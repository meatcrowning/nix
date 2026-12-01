#!/usr/bin/env python3
"""Synthetic compressed saves and a copy of a real save; never runs DF."""
import importlib.util
from pathlib import Path
import struct
import sys
import tempfile
import zlib

spec = importlib.util.spec_from_file_location('classic_install', Path(__file__).with_name('classic-music-install.py'))
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
info = (Path(__file__).parents[1] / 'classic-music/info.txt').read_text()
assert '[ID:' + m.MOD + ']' in info
assert not m.MOD.startswith(('classic', 'vanilla'))
assert m.MOD in m.MODULE_PATH


def raw(path):
    result = bytearray()
    with path.open('rb') as f:
        header = f.read(8)
        while size := f.read(4):
            result.extend(zlib.decompress(f.read(struct.unpack('<I', size)[0])))
    return header, result


with tempfile.TemporaryDirectory() as d:
    d = Path(d)
    source, target = d/'world.sav', d/'patched.sav'
    fields = [['vanilla_music', 'another_mod'], [5306, 2], [5001, 1],
              ['data/vanilla/vanilla_music', 'data/installed_mods/another (2)'],
              ['Vanilla Music', 'Another Mod'], ['53.06', '']]
    original = b'prefix' * 3333 + m.encode(fields) + b'untouched game data' * 3000
    with source.open('wb') as f:
        f.write(struct.pack('<II', 3602, 1))
        for offset in range(0, len(original), 20000):
            block = zlib.compress(original[offset:offset+20000])
            f.write(struct.pack('<I', len(block)) + block)
    m.inject(source, target)
    _, patched = raw(target)
    start, end, before = m.find_vectors(original)
    a, b, after = m.find_vectors(patched)
    assert a == start and patched[:a] == original[:start] and patched[b:] == original[end:]
    assert all(new[:-1] == old for old, new in zip(before, after))
    assert after[0][-1] == m.MOD
    try:
        m.inject(target, d/'again.sav')
    except RuntimeError as e:
        assert 'already present' in str(e)
    else:
        raise AssertionError('duplicate install accepted')
    if len(sys.argv) > 1:
        source = Path(sys.argv[1])
        m.inject(source, target)
        header, before = raw(source)
        header2, after = raw(target)
        start, end, fields = m.find_vectors(before)
        a, b, updated = m.find_vectors(after)
        assert header == header2 and a == start
        assert before[:start] == after[:a] and before[end:] == after[b:]
        if m.LEGACY_MOD in fields[0]:
            index = fields[0].index(m.LEGACY_MOD)
            fields[0][index] = m.MOD
            fields[3][index] = m.MODULE_PATH
            assert fields == updated
        else:
            assert all(new[:-1] == old for old, new in zip(fields, updated))
    print('save injection: split vectors, duplicate rejection and byte-exact preservation outside metadata passed')
