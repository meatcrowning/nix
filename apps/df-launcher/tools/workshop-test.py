"""Scratch-only Workshop update checks; never contacts Steam or the network."""
import importlib.util
import os
from pathlib import Path
import sys
import tempfile

spec = importlib.util.spec_from_file_location('workshop', Path(__file__).resolve().parents[1] / 'workshop.py')
workshop = importlib.util.module_from_spec(spec)
spec.loader.exec_module(workshop)


def acf(stamps):
    items = ''.join(f'\t\t"{item}"\n\t\t{{\n\t\t\t"size"\t\t"1"\n\t\t\t"timeupdated"\t\t"{stamp}"\n'
                    f'\t\t\t"manifest"\t\t"9"\n\t\t}}\n' for item, stamp in stamps.items())
    details = ''.join(f'\t\t"{item}"\n\t\t{{\n\t\t\t"timeupdated"\t\t"1"\n\t\t}}\n' for item in stamps)
    return (f'"AppWorkshop"\n{{\n\t"appid"\t\t"975370"\n\t"WorkshopItemsInstalled"\n\t{{\n{items}\t}}\n'
            f'\t"WorkshopItemDetails"\n\t{{\n{details}\t}}\n}}\n')


with tempfile.TemporaryDirectory(prefix='ulnl-workshop-') as temporary:
    root = Path(temporary)
    os.environ['HOME'] = str(root / 'home')
    manifest = root / 'appworkshop_975370.acf'
    manifest.write_text(acf({'111': 100, '222': 200}))
    assert workshop.installed(manifest) == {'111': 100, '222': 200}
    assert workshop.installed(root / 'missing.acf') == {}
    assert workshop.outdated({'111': 100, '222': 200}, {'111': 150, '222': 200, '333': 9}) == ['111']

    content, mods = root / 'content', root / 'mods'
    for item, version in (('111', '20'), ('222', '7')):
        (content / item / 'scripts').mkdir(parents=True)
        (content / item / 'info.txt').write_text(f'[ID:x]\n[NUMERIC_VERSION:{version}]\n')
        (content / item / 'scripts/a.lua').write_text(item)
    (content / 'notes').mkdir()
    (mods / '222 (7)').mkdir(parents=True)
    assert workshop.install(content, mods) == ['111 (20)']
    assert (mods / '111 (20)/scripts/a.lua').read_text() == '111'
    assert not (mods / '222 (7)/info.txt').exists()
    assert workshop.install(content, mods) == []
    assert not list(mods.glob('.*'))

    # A started client downloads, then is shut down because nobody else uses it.
    steam = root / 'fake-steam'
    steam.write_text(f'''#!{sys.executable}
import sys, time
from pathlib import Path
state = Path({str(root / 'steam-state')!r})
if sys.argv[1:] == ['-shutdown']:
    state.write_text('shutdown')
    sys.exit(0)
assert sys.argv[1:] == ['-silent'], sys.argv
time.sleep(1)
Path({str(manifest)!r}).write_text(Path({str(root / 'next.acf')!r}).read_text())
while state.read_text() != 'shutdown' if state.exists() else True:
    time.sleep(0.2)
''')
    steam.chmod(0o755)
    (root / 'next.acf').write_text(acf({'111': 150, '222': 200}))
    log = root / 'steam.log'
    assert workshop.download(str(steam), manifest, {'111': 150}, ['111'], False, log, wait_started=20) == []
    assert (root / 'steam-state').read_text() == 'shutdown'

    # A client that never delivers times out and reports the item as behind.
    (root / 'steam-state').unlink()
    (root / 'next.acf').write_text(acf({'111': 150, '222': 200}))
    assert workshop.download(str(steam), manifest, {'111': 400}, ['111'], False, log, wait_started=4) == ['111']
print('Workshop manifest parsing, update detection, download wait and mod install passed')
