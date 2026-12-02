"""Exchange complete saves over SSH; differing saves always become separate copies."""
import fcntl
from datetime import datetime, timezone
import uuid
import zlib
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


_digests = None


def _digest_cache():
    return Path.home() / '.local/state/df-launcher/digest-cache.json'


def digest(folder):
    # Hashing every save costs ~30 s per sync. Reuse a digest while every file
    # keeps its device, inode, size, mtime and ctime; utime cannot reset ctime.
    global _digests
    files, signature = [], hashlib.sha256()
    for path in sorted(folder.rglob('*')):
        if path.is_symlink():
            raise RuntimeError('Save contains a symbolic link; sync skipped.')
        if path.name == '.ulnl-origin' and path.parent == folder:
            continue
        if path.is_file():
            info = path.stat()
            files.append((path, info.st_size))
            signature.update(f'{path.relative_to(folder)}\0{info.st_dev}:{info.st_ino}:{info.st_size}:'
                             f'{info.st_mtime_ns}:{info.st_ctime_ns}\0'.encode())
    key = signature.hexdigest()
    if _digests is None:
        try:
            _digests = json.loads(_digest_cache().read_text())
        except (OSError, ValueError):
            _digests = {}
        if not isinstance(_digests, dict):
            _digests = {}
    if key in _digests:
        return _digests[key]
    result = hashlib.sha256()
    for path, size in files:
        result.update(str(path.relative_to(folder)).encode())
        result.update(b'\0')
        result.update(str(size).encode() + b'\0')
        with path.open('rb') as stream:
            for block in iter(lambda: stream.read(1024 * 1024), b''):
                result.update(block)
    _digests[key] = result.hexdigest()
    try:
        path = _digest_cache()
        path.parent.mkdir(parents=True, exist_ok=True)
        pending = path.with_name(f'{path.name}.{os.getpid()}')
        # Keep only the newest entries; old signatures can never match again.
        pending.write_text(json.dumps(dict(list(_digests.items())[-512:])))
        pending.replace(path)
    except OSError:
        pass
    return _digests[key]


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
        known = {digest(folder) for folder in folders(root)} | ignored()
        count = 0
        for folder in folders(staging):
            identity = digest(folder)
            if identity in known:
                continue
            destination = root / folder.name
            if destination.exists():
                destination = root / f'{folder.name[:100]}-from-{source}-{identity[:12]}'
            # A previously imported conflict may have been played or edited locally.
            # Its old hash remains in its name, but it is no longer the same content.
            candidate = destination
            suffix = 2
            while destination.exists() or destination.is_symlink():
                destination = root / f'{candidate.name}-{suffix}'
                suffix += 1
            folder.rename(destination)
            known.add(identity)
            count += 1
        return count


def ignored():
    path = Path.home() / '.local/state/df-launcher/ignored-saves.json'
    return set(json.loads(path.read_text())) if path.exists() else set()


def set_ignored(values):
    path = Path.home() / '.local/state/df-launcher/ignored-saves.json'
    pending = path.with_suffix('.pending')
    pending.write_text(json.dumps(sorted(values)))
    pending.replace(path)


def selected(root, name):
    if not name or name in ('.', '..', 'current') or Path(name).name != name:
        raise RuntimeError('Invalid save name.')
    path = root / name
    if path.is_symlink() or not (path / 'world.sav').is_file():
        raise RuntimeError('Save is unavailable.')
    return path


def game_root():
    return Path(os.environ.get('DF_STEAM_GAME_DIR', Path.home() / '.local/share/Steam/steamapps/common/Dwarf Fortress'))


def game_running():
    # Games launched from Steam do not hold ULNL's lock.
    for process in Path('/proc').glob('[0-9]*/comm'):
        try:
            if process.read_text().strip() == 'dwarfort':
                return True
        except (FileNotFoundError, PermissionError, ProcessLookupError):
            pass
    return False


def remote(command, **kwargs):
    # Keep peer/SSH diagnostics: a busy game and a failed transfer need different remedies.
    with tempfile.TemporaryFile() as errors:
        try:
            return subprocess.run(command, stderr=errors, check=True, timeout=300, **kwargs)
        except subprocess.CalledProcessError as error:
            errors.seek(0)
            detail = errors.read().decode(errors='replace').strip()
            raise RuntimeError(detail or f'Remote save helper exited with code {error.returncode}.') from None


def main():
    action = sys.argv[1]
    from manage import mod_list, option_list, apply_options
    if action == 'inspect':
        print(json.dumps(mod_list(selected(save_root(), sys.argv[2]) / 'world.sav')))
        return
    if action == 'options-list':
        print(json.dumps(option_list(game_root())))
        return
    host = socket.gethostname().split('.')[0]
    peer = 'book' if host == 'top' else 'top'
    state = Path.home() / '.local/state/df-launcher'
    state.mkdir(parents=True, exist_ok=True)
    with (state / 'saves.lock').open('a') as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise RuntimeError('DF or save sync is running; sync postponed.') from None
        if game_running():
            raise RuntimeError('Dwarf Fortress is running; operation postponed.')
        root = save_root()
        if action == 'delete':
            path = selected(root, sys.argv[2])
            identity = digest(path)
            values = ignored()
            values.add(identity)
            set_ignored(values)
            target = state / 'trash' / (datetime.now(timezone.utc).strftime('%Y%m%d-%H%M%S-') + uuid.uuid4().hex[:8])
            target.mkdir(parents=True)
            path.rename(target / path.name)
            print('Save moved to local trash. Sync will not restore this version automatically.')
        elif action == 'rename':
            path = selected(root, sys.argv[2])
            name = sys.argv[3].strip()
            if not name or Path(name).name != name or name in ('.', '..', 'current') or (root / name).exists():
                raise RuntimeError('Choose an unused save folder name.')
            path.rename(root / name)
            print('Save renamed.')
        elif action == 'backup':
            path = selected(root, sys.argv[2])
            target = state / 'backups' / (datetime.now(timezone.utc).strftime('%Y%m%d-%H%M%S-') + uuid.uuid4().hex[:8])
            shutil.copytree(path, target / path.name, symlinks=True)
            print('Save backed up.')
        elif action == 'restore':
            path = Path(sys.argv[2]).resolve()
            trash = (state / 'trash').resolve()
            if path.parent.parent != trash or not (path / 'world.sav').is_file():
                raise RuntimeError('Choose a save folder inside ULNL trash.')
            if (root / path.name).exists():
                raise RuntimeError('A save with this name already exists; rename it before restoring.')
            identity = digest(path)
            path.rename(root / path.name)
            values = ignored()
            values.discard(identity)
            set_ignored(values)
            print('Save restored.')
        elif action == 'options':
            apply_options(game_root(), json.load(sys.stdin), state / 'backups' / ('prefs-' + uuid.uuid4().hex))
            print('Game options saved.')
        elif action == 'manifest':
            print('ulnl-saves-v2:' + ','.join(sorted({digest(folder) for folder in folders(root)} | ignored())))
        elif action == 'export':
            export(root, sys.stdout.buffer, sys.argv[2].split(',') if len(sys.argv) > 2 else ())
        elif action == 'receive':
            receive(root, sys.stdin.buffer, peer)
        elif action == 'sync':
            if host not in ('top', 'book'):
                raise RuntimeError('Automatic sync is configured for top and book only.')
            ssh = ['ssh', '-oBatchMode=yes', '-oConnectTimeout=5', '-oServerAliveInterval=10',
                   '-oServerAliveCountMax=2', peer, '/etc/profiles/per-user/lam/bin/df-launcher-saves']
            manifest = remote([*ssh, 'manifest'], stdout=subprocess.PIPE).stdout.decode().strip()
            if not manifest.startswith('ulnl-saves-v2:'):
                raise RuntimeError('Update ULNL on the other host before syncing provenance.')
            remote_known = set(manifest.removeprefix('ulnl-saves-v2:').split(','))
            if any(len(value) != 64 or any(c not in '0123456789abcdef' for c in value)
                   for value in remote_known if value):
                raise RuntimeError('Invalid remote save manifest.')
            local_known = ','.join(sorted({digest(folder) for folder in folders(root)} | ignored()))
            with tempfile.TemporaryFile() as incoming:
                command = [*ssh, 'export'] + ([local_known] if local_known else [])
                remote(command, stdout=incoming)
                incoming.seek(0)
                count = receive(root, incoming, peer)
            with tempfile.TemporaryFile() as outgoing:
                export(root, outgoing, remote_known)
                outgoing.seek(0)
                remote([*ssh, 'receive'], stdin=outgoing, stdout=subprocess.DEVNULL)
            display_peer = 'air' if peer == 'book' else 'top'
            print(f'Saves synced with {display_peer}; {count} received.')
        else:
            raise RuntimeError('Unknown save action.')


if __name__ == '__main__':
    try:
        main()
    except (OSError, RuntimeError, ValueError, zlib.error, subprocess.SubprocessError, tarfile.TarError) as error:
        detail = ('Other host is offline, busy, or needs ULNL updated.'
                  if isinstance(error, subprocess.SubprocessError) else str(error))
        action = sys.argv[1] if len(sys.argv) > 1 else ''
        label = {'options': 'Could not save game options', 'options-list': 'Could not read game options',
                 'inspect': 'Could not read enabled mods'}.get(action,
                 'Save sync unavailable' if action in ('sync', 'export', 'receive', 'manifest')
                 else 'Could not update saves')
        print(f'{label}. {detail}', file=sys.stderr)
        sys.exit(1)
