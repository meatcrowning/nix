"""Exercise the generated launch helper with fake Steam/DF, never the live apps.

Arguments: capture binary, generated df-direct-game shell script.
"""
import json
import os
from pathlib import Path
import re
import signal
import subprocess
import sys
import tempfile

capture = Path(sys.argv[1]).resolve()
with tempfile.TemporaryDirectory(prefix='ulnl-steam-dispatch-') as temporary:
    root = Path(temporary)
    home = root / 'home'
    game = root / 'game'
    game.mkdir()
    helper = home / '.local/share/df-launcher/capture'
    helper.parent.mkdir(parents=True)
    helper.symlink_to(capture)
    run = home / '.local/state/df-launcher/runs/dispatch'
    run.mkdir(parents=True)
    (run / 'host.log').touch()
    (game / 'dfhack-config').mkdir()
    dwarf = game / 'dwarfort'
    dwarf.write_text(f'#!{sys.executable}\nimport os,json,sys\nprint(json.dumps({{"env":dict(os.environ),"args":sys.argv[1:]}}))\nsys.exit(23)\n')
    dwarf.chmod(0o755)
    steam = root / 'fake-steam'
    steam.write_text(f'''#!{sys.executable}
import json,os,subprocess,sys,time
from pathlib import Path
assert sys.argv[1:4] == ['-silent', '-applaunch', '975370']
Path({str(root / 'steam-client.pid')!r}).write_text(str(os.getpid()))
environment = dict(os.environ)
for key in ('DF_LAUNCHER_RUN_DIR', 'DF_STEAM_OVERLAY'):
    environment.pop(key, None)
subprocess.Popen([{str(capture)!r}, {str(dwarf)!r}, *sys.argv[4:]], cwd={str(game)!r}, env=environment)
time.sleep(30)
''')
    steam.chmod(0o755)
    script, count = re.subn(r'/nix/store/[^\s"/]+/bin/steam(?=\s)', str(steam), Path(sys.argv[2]).read_text())
    assert count == 2, 'Failed to replace both Steam executables; refuse to run'
    launcher = root / 'launch'
    launcher.write_text(script)
    environment = dict(os.environ, HOME=str(home), DF_STEAM_OVERLAY='1')
    for key in ('DISPLAY', 'WAYLAND_DISPLAY', 'LD_PRELOAD'):
        environment.pop(key, None)
    try:
        result = subprocess.run(['bash', str(launcher), '--launch-log', str(run), str(game), 'region with spaces'],
                                env=environment, capture_output=True, timeout=15)
        assert result.returncode == 23, result.stderr
        recorded = json.loads((run / 'game-stdout.txt').read_text())
        assert recorded['env']['DF_LAUNCHER_SAVE'] == 'region with spaces'
        assert recorded['args'] == ['--nosteam-dfhack']
        assert 'code 23' in (run / 'launcher-exit.txt').read_text()
        subprocess.run(['flock', '-n', str(home / '.local/state/df-launcher/saves.lock'), 'true'], check=True)
    finally:
        if (root / 'steam-client.pid').exists():
            os.kill(int((root / 'steam-client.pid').read_text()), signal.SIGTERM)
print('Steam dispatch, callback, selected save, exit status and lock release passed')
