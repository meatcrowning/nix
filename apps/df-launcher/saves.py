"""Exchange complete saves over SSH; differing saves always become separate copies."""
import fcntl
import hashlib
import io
import json
import os
import re
from pathlib import Path
import shutil
import socket
import subprocess
import sys
import tarfile
import tempfile


def save_root():
    game = Path(os.environ.get('DF_STEAM_GAME_DIR', Path.home() / '.local/share/Steam/steamapps/common/Dwarf Fortress'))
    if (game / 'prefs/portable.txt').exists():
        return game / 'save'
    return Path(os.environ.get('XDG_DATA_HOME', Path.home() / '.local/share')) / 'Bay 12 Games/Dwarf Fortress/save'


def digest(folder):
    result = hashlib.sha256()
    for path in sorted(folder.rglob('*')):
        if path.is_symlink():
            raise RuntimeError('Save contains a symbolic link; sync skipped.')
        if path.name == '.ulnl-origin' and path.parent == folder:
            continue
        if path.is_file():
            result.update(str(path.relative_to(folder)).encode())
            result.update(b'\0')
            result.update(str(path.stat().st_size).encode() + b'\0')
            with path.open('rb') as stream:
                for block in iter(lambda: stream.read(1024 * 1024), b''):
                    result.update(block)
    return result.hexdigest()


def folders(root):
    return sorted(p for p in root.iterdir() if p.is_dir() and not p.is_symlink()
                  and p.name != 'current' and (p / 'world.sav').is_file()) if root.exists() else []


def provenance(folder, identity):
    try:
        previous = json.loads((folder / '.ulnl-origin').read_text())
    except (OSError, ValueError):
        previous = {}
    if not isinstance(previous, dict):
        previous = {}
    host = previous.get('host') if previous.get('digest') == identity else None
    legacy = re.search(r'-from-(top|book)-([0-9a-f]{12})$', folder.name)
    if legacy and identity.startswith(legacy[2]):
        host = legacy[1]
    if host not in ('top', 'book'):
        host = socket.gethostname().split('.')[0]
    world = (folder / 'world.sav').stat()
    return {'host': host, 'digest': identity, 'world_mtime_ms': world.st_mtime_ns // 1_000_000,
            'world_size': world.st_size}


def export(root, stream, known=()):
    with tarfile.open(fileobj=stream, mode='w|') as archive:
        for folder in folders(root):
            identity = digest(folder)
            data = json.dumps(provenance(folder, identity)).encode()
            marker = folder / '.ulnl-origin'
            if not marker.exists() or marker.read_bytes() != data:
                marker.write_bytes(data)
            if identity in known:
                continue
            archive.add(folder, arcname=folder.name,
                        filter=lambda member: None if member.name == folder.name + '/.ulnl-origin' else member)
            member = tarfile.TarInfo(folder.name + '/.ulnl-origin')
            member.size = len(data)
            archive.addfile(member, io.BytesIO(data))


def receive(root, stream, source):
    root.mkdir(parents=True, exist_ok=True)
    # Stage on the destination filesystem; expose each complete save atomically.
    with tempfile.TemporaryDirectory(prefix='.ulnl-', dir=root) as temporary:
        staging = Path(temporary)
        with tarfile.open(fileobj=stream, mode='r|') as archive:
            for member in archive:
                path = Path(member.name)
                if path.is_absolute() or '..' in path.parts or not path.parts or path.parts[0] == 'current':
                    raise RuntimeError('Unsafe save archive path.')
                target = staging / path
                if member.isdir():
                    target.mkdir(parents=True, exist_ok=True)
                elif member.isfile():
                    target.parent.mkdir(parents=True, exist_ok=True)
                    with archive.extractfile(member) as incoming, target.open('xb') as output:
                        shutil.copyfileobj(incoming, output)
                    os.utime(target, (member.mtime, member.mtime))
                else:
                    raise RuntimeError('Save archive contains a link or special file.')
        known = {digest(folder) for folder in folders(root)}
        count = 0
        for folder in folders(staging):
            identity = digest(folder)
            if identity in known:
                continue
            destination = root / folder.name
            if destination.exists():
                destination = root / f'{folder.name[:100]}-from-{source}-{identity[:12]}'
            if destination.exists():
                raise RuntimeError('Conflicting save destination; original preserved.')
            folder.rename(destination)
            known.add(identity)
            count += 1
        return count


def main():
    action = sys.argv[1]
    host = socket.gethostname().split('.')[0]
    peer = 'book' if host == 'top' else 'top'
    state = Path.home() / '.local/state/df-launcher'
    state.mkdir(parents=True, exist_ok=True)
    with (state / 'saves.lock').open('a') as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise RuntimeError('DF or save sync is running; sync postponed.') from None
        # Also protect games launched from Steam, outside ULNL's lock.
        for process in Path('/proc').glob('[0-9]*/comm'):
            try:
                if process.read_text().strip() == 'dwarfort':
                    raise RuntimeError('Dwarf Fortress is running; sync postponed.')
            except (FileNotFoundError, PermissionError, ProcessLookupError):
                pass
        root = save_root()
        if action == 'manifest':
            print('ulnl-saves-v2:' + ','.join(digest(folder) for folder in folders(root)))
        elif action == 'export':
            export(root, sys.stdout.buffer, sys.argv[2].split(',') if len(sys.argv) > 2 else ())
        elif action == 'receive':
            receive(root, sys.stdin.buffer, peer)
        elif action == 'sync':
            if host not in ('top', 'book'):
                raise RuntimeError('Automatic sync is configured for top and book only.')
            ssh = ['ssh', '-oBatchMode=yes', '-oConnectTimeout=5', '-oServerAliveInterval=10',
                   '-oServerAliveCountMax=2', peer, '/etc/profiles/per-user/lam/bin/df-launcher-saves']
            with tempfile.TemporaryFile() as errors:
                manifest = subprocess.run([*ssh, 'manifest'], stdout=subprocess.PIPE, stderr=errors,
                                          check=True, timeout=300).stdout.decode().strip()
            if not manifest.startswith('ulnl-saves-v2:'):
                raise RuntimeError('Update ULNL on the other host before syncing provenance.')
            remote_known = set(manifest.removeprefix('ulnl-saves-v2:').split(','))
            if any(len(value) != 64 or any(c not in '0123456789abcdef' for c in value)
                   for value in remote_known if value):
                raise RuntimeError('Invalid remote save manifest.')
            local_known = ','.join(digest(folder) for folder in folders(root))
            with tempfile.TemporaryFile() as incoming, tempfile.TemporaryFile() as errors:
                command = [*ssh, 'export'] + ([local_known] if local_known else [])
                subprocess.run(command, stdout=incoming, stderr=errors, check=True, timeout=300)
                incoming.seek(0)
                count = receive(root, incoming, peer)
            with tempfile.TemporaryFile() as outgoing, tempfile.TemporaryFile() as errors:
                export(root, outgoing, remote_known)
                outgoing.seek(0)
                subprocess.run([*ssh, 'receive'], stdin=outgoing, stdout=subprocess.DEVNULL,
                               stderr=errors, check=True, timeout=300)
            print(f'Saves synced with {peer}; {count} received. Differing copies are kept separately.')
        else:
            raise RuntimeError('Unknown save action.')


if __name__ == '__main__':
    try:
        main()
    except (OSError, RuntimeError, subprocess.SubprocessError, tarfile.TarError) as error:
        detail = ('Other host is offline, busy, or needs ULNL updated.'
                  if isinstance(error, subprocess.SubprocessError) else str(error))
        print(f'Save sync unavailable; local saves preserved. {detail}', file=sys.stderr)
        sys.exit(1)
