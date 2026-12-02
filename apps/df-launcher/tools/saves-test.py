"""Scratch-only save exchange checks; never contacts either host."""
import importlib.util
import io
import json
import os
import shutil
from pathlib import Path
import tarfile
import tempfile
import sys

# The digest cache and ignore list live under HOME; keep both in scratch.
home = tempfile.TemporaryDirectory()
os.environ['HOME'] = home.name
spec = importlib.util.spec_from_file_location('saves', Path(__file__).resolve().parents[1] / 'saves.py')
saves = importlib.util.module_from_spec(spec)
spec.loader.exec_module(saves)
# Untagged saves take the local hostname; pin it so results match on both hosts.
saves.socket.gethostname = lambda: 'top'


def archive(root):
    stream = io.BytesIO()
    saves.export(root, stream)
    stream.seek(0)
    return stream


with tempfile.TemporaryDirectory() as temporary:
    root = Path(temporary)
    top, book = root / 'top', root / 'book'
    world = top / 'region1'
    world.mkdir(parents=True)
    (world / 'world.sav').write_bytes(b'top progress')
    (world / 'nested').mkdir()
    (world / 'nested/data').write_bytes(b'more data')
    assert saves.receive(book, archive(top), 'top') == 1
    assert saves.digest(world) == saves.digest(book / 'region1')
    assert saves.receive(book, archive(top), 'top') == 0
    (book / 'region1/world.sav').write_bytes(b'book progress')
    assert saves.receive(book, archive(top), 'top') == 1
    assert (book / 'region1/world.sav').read_bytes() == b'book progress'
    assert len(saves.folders(book)) == 2
    assert saves.receive(top, archive(book), 'book') == 1
    assert saves.receive(book, archive(top), 'top') == 0
    assert saves.receive(top, archive(book), 'book') == 0
    assert len(saves.folders(top)) == 2
    # Reimport an old version after its conflict copy has itself changed.
    identity = saves.digest(world)
    collision = book / f'region1-from-top-{identity[:12]}'
    assert collision.exists()
    (collision / 'world.sav').write_bytes(b'played imported conflict')
    assert saves.receive(book, archive(top), 'top') == 1
    assert (collision / 'world.sav').read_bytes() == b'played imported conflict'
    assert saves.digest(book / (collision.name + '-2')) == identity
    assert saves.receive(book, archive(top), 'top') == 0
    for name, kind in [('../escape', tarfile.REGTYPE), ('/absolute', tarfile.REGTYPE),
                       ('region/link', tarfile.SYMTYPE), ('current/world.sav', tarfile.REGTYPE)]:
        stream = io.BytesIO()
        with tarfile.open(fileobj=stream, mode='w') as output:
            member = tarfile.TarInfo(name)
            member.type = kind
            output.addfile(member)
        stream.seek(0)
        try:
            saves.receive(book, stream, 'top')
        except RuntimeError:
            pass
        else:
            raise AssertionError(name)
    # Provenance survives a transfer, but local changes acquire the new host.
    original_hostname = saves.socket.gethostname
    saves.socket.gethostname = lambda: 'top'
    version = saves.digest(world)
    archive(top)
    assert json.loads((world / '.ulnl-origin').read_text())['host'] == 'top'
    assert saves.digest(world) == version
    legacy = top / ('legacy-from-book-' + version[:12])
    shutil.copytree(world, legacy)
    assert saves.provenance(legacy, version)['host'] == 'book'
    saves.socket.gethostname = lambda: 'book'
    assert saves.provenance(world, version)['host'] == 'top'
    (world / 'world.sav').write_bytes(b'new book progress')
    assert saves.provenance(world, saves.digest(world))['host'] == 'book'
    saves.socket.gethostname = original_hostname
    (world / 'link').symlink_to(root)
    try:
        archive(top)
    except RuntimeError:
        pass
    else:
        raise AssertionError('symlink was exported')
    # Cached digests: reused for unchanged files, never for rewritten ones,
    # even when a rewrite restores the old size and mtime.
    (world / 'link').unlink()
    cached = root / 'cached'
    cached.mkdir()
    (cached / 'world.sav').write_bytes(b'aaaa')
    first = saves.digest(cached)
    assert (Path(home.name) / '.local/state/df-launcher/digest-cache.json').is_file()
    hashed = []
    real_open = Path.open
    Path.open = lambda self, *a, **k: (hashed.append(self), real_open(self, *a, **k))[1]
    assert saves.digest(cached) == first and not hashed
    Path.open = real_open
    stat = (cached / 'world.sav').stat()
    (cached / 'world.sav').write_bytes(b'bbbb')
    os.utime(cached / 'world.sav', ns=(stat.st_atime_ns, stat.st_mtime_ns))
    assert saves.digest(cached) != first
    saves._digests = None
    assert saves.digest(cached) != first
print('save round-trip, idempotence, conflicting progress, digest cache and unsafe archives passed')

# Real child failures retain diagnostics instead of blaming connectivity.
try:
    saves.remote([sys.executable, '-c',
                  'import sys; print("save lock is busy", file=sys.stderr); sys.exit(1)'])
except RuntimeError as error:
    assert str(error) == 'save lock is busy', str(error)
else:
    raise AssertionError('remote failure was swallowed')
assert saves.remote([sys.executable, '-c', 'pass']).returncode == 0
print('remote save diagnostics passed')
