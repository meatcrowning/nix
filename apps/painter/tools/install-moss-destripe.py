#!/usr/bin/env python3
"""Install a pinned MOSS companion LoRA (SFT destripe, or Kromoss turbo) on the ComfyUI model host."""
import hashlib
import json
import os
from pathlib import Path
import tempfile
from urllib.request import urlopen


def _digest(path):
    digest = hashlib.sha256()
    with open(path, 'rb') as fh:
        while chunk := fh.read(8 * 1024 * 1024):
            digest.update(chunk)
    return digest.hexdigest()


def install(root, key='destripe'):
    spec = json.loads((Path(__file__).resolve().parents[1] /
                       'families/moss_image.json').read_text())[key]
    dest = root / 'loras' / spec['file']
    if dest.exists():
        if _digest(dest) != spec['sha256']:
            raise RuntimeError('Existing file has a different checksum: ' + str(dest))
        return dest
    dest.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=dest.parent, suffix='.download', delete=False) as out:
        temp = Path(out.name)
        try:
            digest = hashlib.sha256()
            with urlopen(spec['url'], timeout=60) as response:
                while chunk := response.read(8 * 1024 * 1024):
                    digest.update(chunk)
                    out.write(chunk)
            out.flush()
            if digest.hexdigest() != spec['sha256']:
                raise RuntimeError('Downloaded ' + key + ' checksum mismatch')
            os.chmod(temp, 0o644)
            # Do not replace another install that won the race.
            os.link(temp, dest)
        finally:
            temp.unlink(missing_ok=True)
    return dest


if __name__ == '__main__':
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--root', type=Path, default=Path(os.environ.get('PAINTER_MODELS', '/home/lam/models')))
    parser.add_argument('--turbo', action='store_true', help='install the Kromoss OPD-priming turbo LoRA instead')
    args = parser.parse_args()
    print(install(args.root, 'turbo' if args.turbo else 'destripe'))
