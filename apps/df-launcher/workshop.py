"""Bring installed Workshop mods up to date before a launch.

DF copies Workshop downloads into its mods folder only when it can reach a
running Steam client, and direct launches run without one. This asks Steam's
public API whether any installed item changed, lets a silent Steam client
download the update, and copies every Workshop version DF lacks into mods/.
Every failure is reported and skipped so the game still launches.
"""
import argparse
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import time
import urllib.parse
import urllib.request

APP = '975370'
API = 'https://api.steampowered.com/ISteamRemoteStorage/GetPublishedFileDetails/v1/'


def steam_root():
    return Path(os.environ.get('DF_STEAM_ROOT', Path.home() / '.local/share/Steam'))


def mods_root():
    game = Path(os.environ.get('DF_STEAM_GAME_DIR', steam_root() / 'steamapps/common/Dwarf Fortress'))
    if (game / 'prefs/portable.txt').exists():
        return game / 'mods'
    return Path(os.environ.get('XDG_DATA_HOME', Path.home() / '.local/share')) / 'Bay 12 Games/Dwarf Fortress/mods'


def installed(manifest):
    """Item ID -> timeupdated from the WorkshopItemsInstalled block of Steam's ACF file."""
    try:
        text = manifest.read_text(errors='replace')
    except OSError:
        return {}
    block = re.search(r'"WorkshopItemsInstalled"\s*\{((?:\s*"\d+"\s*\{[^{}]*\})*)\s*\}', text)
    if not block:
        return {}
    items = {}
    for item, body in re.findall(r'"(\d+)"\s*\{([^{}]*)\}', block.group(1)):
        stamp = re.search(r'"timeupdated"\s*"(\d+)"', body)
        items[item] = int(stamp.group(1)) if stamp else 0
    return items


def remote(items, timeout=10):
    """Item ID -> time_updated published on the Workshop."""
    form = {'itemcount': str(len(items))}
    form.update({f'publishedfileids[{n}]': item for n, item in enumerate(items)})
    request = urllib.request.Request(API, urllib.parse.urlencode(form).encode())
    with urllib.request.urlopen(request, timeout=timeout) as response:
        details = json.load(response)['response']['publishedfiledetails']
    return {d['publishedfileid']: int(d['time_updated']) for d in details
            if d.get('result') == 1 and d.get('time_updated')}


def outdated(local, published):
    return sorted(item for item, stamp in published.items() if item in local and stamp > local[item])


def steam_running():
    try:
        pid = int((Path.home() / '.steam/steam.pid').read_text().strip())
        return Path(f'/proc/{pid}/comm').read_text().strip() == 'steam'
    except (OSError, ValueError):
        return False


def download(steam, manifest, published, pending, keep, log, wait_started=300, wait_running=120):
    """Let Steam fetch pending items; return the IDs still behind."""
    client = None
    if steam_running():
        limit = wait_running
    else:
        with open(log, 'ab') as output:
            client = subprocess.Popen([steam, '-silent'], stdin=subprocess.DEVNULL, stdout=output,
                                      stderr=subprocess.STDOUT, start_new_session=True)
        limit = wait_started
    print(f'Waiting for Steam to download {len(pending)} mod update(s).', flush=True)
    deadline = time.monotonic() + limit
    while pending and time.monotonic() < deadline:
        time.sleep(2)
        pending = outdated(installed(manifest), {item: published[item] for item in pending})
    if client and not keep:
        subprocess.run([steam, '-shutdown'], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                       stderr=subprocess.DEVNULL, timeout=60, check=False)
        try:
            client.wait(timeout=60)
        except subprocess.TimeoutExpired:
            client.terminate()
    return pending


def numeric_version(folder):
    try:
        found = re.search(r'\[NUMERIC_VERSION:(\d+)\]', (folder / 'info.txt').read_text(errors='replace'))
    except OSError:
        return None
    return found.group(1) if found else None


def install(content, mods):
    """Copy each Workshop version missing from mods/ under DF's '<id> (<version>)' name."""
    copied = []
    if not content.is_dir():
        return copied
    mods.mkdir(parents=True, exist_ok=True)
    for folder in sorted(content.iterdir()):
        version = folder.is_dir() and folder.name.isdigit() and numeric_version(folder)
        if not version:
            continue
        target = mods / f'{folder.name} ({version})'
        if target.exists():
            continue
        staging = mods / f'.{folder.name} ({version}).ulnl-partial'
        shutil.rmtree(staging, ignore_errors=True)
        shutil.copytree(folder, staging, symlinks=True)
        staging.rename(target)
        copied.append(target.name)
    return copied


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--steam', required=True)
    parser.add_argument('--log', default='')
    parser.add_argument('--keep-steam', action='store_true', help='leave a started client running')
    args = parser.parse_args()
    workshop = steam_root() / 'steamapps/workshop'
    manifest = workshop / f'appworkshop_{APP}.acf'
    local = installed(manifest)
    if local:
        try:
            published = remote(sorted(local))
        except Exception as error:  # offline or API change: launch with what is installed
            print(f'Workshop update check skipped: {error}', flush=True)
            published = {}
        pending = outdated(local, published)
        if pending:
            try:
                behind = download(args.steam, manifest, published, pending, args.keep_steam, args.log or os.devnull)
            except Exception as error:
                print(f'Workshop download failed: {error}', flush=True)
                behind = pending
            if behind:
                print(f'Steam did not finish {len(behind)} mod update(s): {", ".join(behind)}', flush=True)
    try:
        copied = install(workshop / f'content/{APP}', mods_root())
    except OSError as error:
        print(f'Installing Workshop mods failed: {error}', flush=True)
        return
    for name in copied:
        print(f'Installed Workshop mod {name}', flush=True)


if __name__ == '__main__':
    sys.exit(main())
