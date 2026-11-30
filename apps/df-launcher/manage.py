"""Save inspection and supported DF preference editing. No game process required."""
import json
import os
from pathlib import Path
import re
import shutil
import struct
import tempfile
import zlib


def mod_list(path):
    """Recognize the parallel ID/version/source/name vectors, never infer mods from raws."""
    blob = bytearray()
    examined = 0
    with path.open('rb') as stream:
        header = stream.read(8)
        if len(header) != 8 or struct.unpack('<II', header) not in ((3600, 1), (3602, 1)):
            raise RuntimeError('Mod details are unavailable for this save version.')
        for _ in range(4000):
            size = stream.read(4)
            if len(size) != 4:
                break
            size = struct.unpack('<I', size)[0]
            if size > 1024 * 1024:
                break
            block = zlib.decompressobj().decompress(stream.read(size), 65536)
            blob.extend(block)
            if len(blob) > 64 * 1024 * 1024:
                break
            # Candidate vectors may span chunks; retry the previous chunk too.
            start = max(0, examined - 65536)
            for match in re.finditer(rb'vanilla_[a-z_]{3,64}', blob[start:]):
                offset = start + match.start() - 6
                try:
                    count = struct.unpack_from('<I', blob, offset)[0]
                    if not 1 <= count <= 1024:
                        continue
                    cursor = offset + 4
                    def strings():
                        nonlocal cursor
                        n = struct.unpack_from('<I', blob, cursor)[0]
                        cursor += 4
                        if n != count:
                            raise ValueError()
                        return entries()
                    def entries():
                        nonlocal cursor
                        result = []
                        for _ in range(count):
                            length = struct.unpack_from('<H', blob, cursor)[0]
                            cursor += 2
                            if not 0 < length <= 4096 or cursor + length > len(blob):
                                raise ValueError()
                            value = bytes(blob[cursor:cursor + length]).decode('utf-8')
                            if any(ord(c) < 32 for c in value):
                                raise ValueError()
                            cursor += length
                            result.append(value)
                        return result
                    ids = entries()
                    n = struct.unpack_from('<I', blob, cursor)[0]
                    cursor += 4
                    if n != count:
                        continue
                    versions = struct.unpack_from('<' + 'I' * count, blob, cursor)
                    cursor += 4 * count
                    # DF stores current and earliest-compatible numeric versions.
                    n = struct.unpack_from('<I', blob, cursor)[0]
                    if n != count:
                        continue
                    cursor += 4 + 4 * count
                    paths = strings()
                    names = strings()
                    if not all(p.startswith(('data/vanilla/', 'data/installed_mods/', 'mods/', 'data/mods/')) for p in paths):
                        continue
                    return [{'id': i, 'name': n, 'version': v, 'vanilla': p.startswith('data/vanilla/')}
                            for i, n, v, p in zip(ids, names, versions, paths)]
                except (ValueError, UnicodeError, struct.error):
                    pass
            examined = len(blob)
    raise RuntimeError('No supported mod list found in this save.')


# Expose only preferences present in DF's own current/default files.
OPTIONS = [
    ('init', 'WINDOWED', 'Windowed', 'bool', None),
    ('init', 'FPS', 'Show FPS', 'bool', None),
    ('init', 'FPS_CAP', 'Simulation FPS limit (0 = unlimited)', 'int', [0, 1000]),
    ('init', 'G_FPS_CAP', 'Graphics FPS limit', 'int', [1, 360]),
    ('init', 'INTERFACE_SCALING_TO_DESIRED_GRID', 'Fit interface to desired grid', 'bool', None),
    ('init', 'INTERFACE_SCALING_PERCENTAGE', 'Manual interface scale (%)', 'int', [50, 300]),
    ('init', 'SOUND', 'Sound', 'bool', None),
    ('init', 'MASTER_VOLUME', 'Master volume', 'int', [0, 255]),
    ('init', 'MUSIC_VOLUME', 'Music volume', 'int', [0, 255]),
    ('init', 'AMBIENCE_VOLUME', 'Ambience volume', 'int', [0, 255]),
    ('init', 'SFX_VOLUME', 'Effects volume', 'int', [0, 255]),
    ('init', 'UI_VOLUME', 'UI volume', 'int', [0, 255]),
    ('d_init', 'AUTOSAVE', 'Autosave', 'choice', ['NONE', 'SEASONAL', 'SEMIANNUAL', 'YEARLY']),
    ('d_init', 'AUTOSAVE_PAUSE', 'Pause on autosave', 'bool', None),
    ('d_init', 'PAUSE_ON_LOAD', 'Pause on load', 'bool', None),
    ('d_init', 'POPULATION_CAP', 'Population cap', 'int', [0, 10000]),
    ('d_init', 'STRICT_POPULATION_CAP', 'Strict population cap', 'int', [0, 10000]),
    ('d_init', 'VISITOR_CAP', 'Visitor cap', 'int', [0, 1000]),
]


def preferences(game):
    data = Path(os.environ.get('XDG_DATA_HOME', Path.home() / '.local/share')) / 'Bay 12 Games/Dwarf Fortress'
    return (game if (game / 'prefs/portable.txt').exists() else data) / 'prefs'


def option_list(game):
    result = []
    for file, key, label, kind, limits in OPTIONS:
        path = preferences(game) / (file + '.txt')
        default = game / 'data/init' / (file + '_default.txt')
        text = path.read_text() if path.exists() else default.read_text() if default.exists() else ''
        values = re.findall(r'\[' + key + r':([^\]\r\n]+)\]', text)
        if values:
            result.append(dict(file=file, key=key, label=label, kind=kind, limits=limits, value=values[-1],
                               help={'INTERFACE_SCALING_PERCENTAGE': 'Used when interface grid fitting is disabled.',
                                     'POPULATION_CAP': 'Limits immigration. Births can continue above this cap.',
                                     'STRICT_POPULATION_CAP': 'Also limits new pregnancies. Existing pregnancies and special arrivals can exceed it.'}.get(key, '')))
    return result


def apply_options(game, values, backup):
    definitions = {entry['key']: entry for entry in option_list(game)}
    changes = {}
    for key, value in values.items():
        if key not in definitions:
            raise RuntimeError('Unsupported preference: ' + key)
        item = definitions[key]
        value = str(value)
        if item['kind'] == 'bool' and value not in ('YES', 'NO'):
            raise RuntimeError('Invalid checkbox value.')
        if item['kind'] == 'choice' and value not in item['limits']:
            raise RuntimeError('Invalid preference choice.')
        if item['kind'] == 'int' and not item['limits'][0] <= int(value) <= item['limits'][1]:
            raise RuntimeError('Preference is out of range.')
        changes.setdefault(item['file'], {})[key] = value
    pending = []
    try:
        for file, fields in changes.items():
            path = preferences(game) / (file + '.txt')
            default = game / 'data/init' / (file + '_default.txt')
            original = path.read_bytes() if path.exists() else default.read_bytes()
            text = original.decode()
            for key, value in fields.items():
                text = re.sub(r'\[' + key + r':[^\]\r\n]+\]', '[' + key + ':' + value + ']', text)
            path.parent.mkdir(parents=True, exist_ok=True)
            backup.mkdir(parents=True, exist_ok=True)
            (backup / path.name).write_bytes(original)
            fd, name = tempfile.mkstemp(prefix='.ulnl-', dir=path.parent)
            with os.fdopen(fd, 'w') as stream:
                stream.write(text)
            pending.append((Path(name), path))
        for temporary, path in pending:
            temporary.replace(path)
    finally:
        for temporary, _ in pending:
            temporary.unlink(missing_ok=True)
