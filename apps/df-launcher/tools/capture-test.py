"""Run with a compiled capture helper as argv[1]; uses scratch files only."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time

binary = Path(sys.argv[1]).resolve()
with tempfile.TemporaryDirectory(prefix="df-ambience-capture-") as temporary:
    root = Path(temporary)
    home = root / "home"
    library = home / ".local/share/df-launcher/ambience.so"
    library.parent.mkdir(parents=True)
    source = root / "empty.c"
    source.write_text("int placeholder;\n")
    subprocess.run(["gcc", "-shared", "-fPIC", str(source), "-o", str(library)], check=True)
    child = root / "child.py"
    child.write_text("import os,json; print(json.dumps(dict(os.environ)))\n")
    for label in ("enabled", "disabled", "blocked", "missing"):
        work = root / label
        work.mkdir()
        (work / "dfhack-config").mkdir()
        run = work / "run"
        run.mkdir()
        environment = dict(os.environ, HOME=str(home), LD_PRELOAD=str(library))
        environment.pop("DF_AMBIENCE_FIX", None)
        environment.pop("DF_AMBIENCE_STATE", None)
        if label == "disabled":
            environment["DF_AMBIENCE_FIX"] = "0"
        if label == "blocked":
            (work / "dfhack-config/scripts").write_text("not a directory")
        if label == "missing":
            library.rename(library.with_suffix(".disabled"))
            environment.pop("LD_PRELOAD")
        result = subprocess.run(
            [str(binary), "--capture-game", str(run), sys.executable, str(child)],
            env=environment, cwd=work, text=True, capture_output=True, check=True)
        child_environment = json.loads(result.stdout)
        script = work / "dfhack-config/scripts/df-launcher-ambience.lua"
        if label == "enabled":
            assert child_environment["DF_AMBIENCE_STATE"] == str(run / "ambience-state.txt")
            assert child_environment["LD_PRELOAD"] == f"{library}:{library}"
            assert script.read_text() == (Path(__file__).parent.parent / "ambience.lua").read_text()
            assert "df-launcher-ambience" in (work / "dfhack-config/init/dfhack.df-launcher-ambience.init").read_text()
        else:
            assert "DF_AMBIENCE_STATE" not in child_environment
            assert not script.exists()
        shim = work / "dfhack-config/scripts/internal/dwarf-talk/compatibility.lua"
        if label == "blocked":
            assert "Activity observer unavailable:" in (run / "game.txt").read_text()
            assert "Linux mod shims unavailable:" in (run / "game.txt").read_text()
        else:
            mute = work / "dfhack-config/scripts/mute-job-cancellation.lua"
            assert mute.read_text() == (Path(__file__).parent.parent / "mute-job-cancellation.lua").read_text()
            assert "mute-job-cancellation" in (work / "dfhack-config/init/onMapLoad.mute-job-cancellation.init").read_text()
            # Shims are independent of the ambience repair switch.
            source = Path(__file__).parent.parent / "shims/dwarf-talk-compatibility.lua"
            assert shim.read_text() == source.read_text()
            for installed, owned in (
                ("internal/df-launcher/ui-policy.lua", "ui-policy.lua"),
                ("internal/df-launcher/toolbar.lua", "toolbar.lua"),
                ("internal/df-launcher/hover-details.lua", "hover-details.lua"),
                ("herald-button.lua", "herald-button-ui.lua"),
                ("dwarf-talk.lua", "dwarf-talk-ui.lua"),
                ("dwarf-talk-launcher.lua", "dwarf-talk-launcher-ui.lua"),
                ("detailed_weather.lua", "detailed_weather-ui.lua"),
            ):
                assert (work / "dfhack-config/scripts" / installed).read_text() == (
                    source.parent / owned).read_text()
            assert "flowing_waves.waves" in (work / "dfhack-config/init/onMapLoad.improved-water.init").read_text()
        assert "Exited with code 0" in (run / "game-result.txt").read_text()
        print(label, "passed")

    # Exercise the outer Steam entry point, including runtimes with a -- game
    # boundary and Steam launching dwarfort as the command itself.
    library.with_suffix(".disabled").rename(library)
    game = root / "dwarfort"
    game.write_text(f"#!{sys.executable}\nimport os,json,sys\nprint(json.dumps({{'env':dict(os.environ),'args':sys.argv[1:]}}))\n")
    game.chmod(0o755)
    runtime = root / "runtime"
    runtime.write_text('#!/bin/sh\nwhile [ "$1" != "--" ]; do shift; done\nshift\nexec "$@"\n')
    runtime.chmod(0o755)
    runtime_command = [str(runtime), "--runtime-option", "--", str(game)]
    save = 'autosave 1 "quoted"'
    for label, command in (("direct-game", [str(game)]),
                           ("steam-runtime", runtime_command),
                           ("direct-save", ["--direct-save", save, *runtime_command])):
        work = root / label
        work.mkdir()
        (work / "dfhack-config").mkdir()
        environment = dict(os.environ, HOME=str(home))
        for key in ("LD_PRELOAD", "DF_AMBIENCE_FIX", "DF_AMBIENCE_STATE",
                    "DF_LAUNCHER_SAVE", "DF_LAUNCHER_SAVE_LOG"):
            environment.pop(key, None)
        subprocess.run([str(binary), *command, "argument with spaces"], cwd=work,
                       env=environment, capture_output=True, check=True)
        runs = sorted((home / ".local/state/df-launcher/runs").iterdir())
        run = runs[-1]
        recorded = json.loads((run / "process-stdout.txt").read_text())
        assert recorded["env"]["LD_PRELOAD"] == str(library)
        assert recorded["env"]["DF_AMBIENCE_STATE"] == str(run / "ambience-state.txt")
        assert recorded["args"] == ["argument with spaces"]
        loader = work / "dfhack-config/scripts/df-launcher-load-save.lua"
        if label == "direct-save":
            assert recorded["env"]["DF_LAUNCHER_SAVE"] == save
            assert recorded["env"]["DF_LAUNCHER_SAVE_LOG"] == str(run / "save-load.txt")
            assert loader.read_text() == (Path(__file__).parent.parent / "load-save.lua").read_text()
        else:
            assert "DF_LAUNCHER_SAVE" not in recorded["env"]
            assert "DF_LAUNCHER_SAVE_LOG" not in recorded["env"]
            assert not loader.exists()
        assert "Game: Exited with code 0" in (run / "result.txt").read_text()
        print(label, "passed")

    # A launch from the Qt pane has its own run directory. The live runtime
    # streams should stop at the game boundary while the exit is still recorded.
    run = root / "gui run"
    run.mkdir()
    (run / "host.log").touch()
    runtime.write_text('#!/bin/sh\necho "runtime ready"\necho "runtime warning" >&2\n'
                       'while [ "$1" != "--" ]; do shift; done\nshift\nexec "$@"\n')
    game.write_text('#!/bin/sh\necho "regular game output"\necho "game stderr" >&2\nexit 23\n')
    environment["DF_LAUNCHER_RUN_DIR"] = str(run)
    result = subprocess.run([str(binary), "--direct-save", save, *runtime_command],
                            cwd=work, env=environment, capture_output=True)
    assert result.returncode == 23
    assert (run / "process-stdout.txt").read_text() == "runtime ready\n"
    assert (run / "process-stderr.txt").read_text() == "runtime warning\n"
    assert (run / "game-stdout.txt").read_text() == "regular game output\n"
    assert (run / "game-stderr.txt").read_text() == "game stderr\n"
    assert "Game: Exited with code 23" in (run / "game.txt").read_text()
    assert "Game runtime: Exited with code 23" in (run / "run.txt").read_text()
    print("launcher diagnostics passed")

    # A force-quit request is scoped to one run, even when another game is alive.
    game.write_text('#!/bin/sh\nprintf "%s\\n" "${DF_LAUNCHER_MOD_PROFILE-unset}"\nexec sleep 30\n')
    launches = []
    try:
        for label, args in (("profile play", ["--direct"]), ("profile save", ["--direct-save", save])):
            run = root / label
            run.mkdir()
            (run / "host.log").touch()
            (run / "mods.json").write_text('["selected_mod"]\n')
            child = subprocess.Popen([str(binary), *args, *runtime_command], cwd=work,
                                     env=dict(environment, DF_LAUNCHER_RUN_DIR=str(run)))
            launches.append((run, child))
        for run, child in launches:
            deadline = time.monotonic() + 5
            output = run / "game-stdout.txt"
            while (not output.exists() or output.stat().st_size == 0) and time.monotonic() < deadline:
                assert child.poll() is None
                time.sleep(0.05)
            expected = run / "mods.json" if run.name == "profile play" else "unset"
            assert output.read_text().strip() == str(expected)
        for run, child in launches:
            (run / "kill-request").touch()
            assert child.wait(timeout=5) == 137
            assert "Terminated by signal 9" in (run / "result.txt").read_text()
            if run.name == "profile play":
                assert launches[1][1].poll() is None
        print("run-scoped force quit and mod profile passed")
    finally:
        for run, child in launches:
            (run / "kill-request").touch()
            child.wait(timeout=5)

    # A fake renderer proves overlay injection happens at the game boundary.
    child = root / "overlay-child.py"
    child.write_text("import os,json; print(json.dumps(dict(os.environ)))\n")
    renderer = root / "gameoverlayrenderer.so"
    renderer.symlink_to(library)
    for enabled in ("0", "1"):
        run = root / ("overlay-" + enabled)
        run.mkdir()
        environment = dict(os.environ, HOME=str(home), DF_STEAM_OVERLAY=enabled,
                           DF_STEAM_RENDERER=str(renderer), DF_AMBIENCE_FIX="0",
                           DISABLE_VK_LAYER_VALVE_steam_overlay_1="1")
        environment["LD_PRELOAD"] = str(renderer)
        result = subprocess.run([str(binary), "--capture-game", str(run), sys.executable, str(child)],
                                cwd=root, env=environment, capture_output=True, text=True, check=True)
        recorded = json.loads(result.stdout)
        assert (str(renderer) in recorded["LD_PRELOAD"]) == (enabled == "1")
        assert ("DISABLE_VK_LAYER_VALVE_steam_overlay_1" in recorded) == (enabled == "0")
    print("overlay switch at game boundary passed")

    # An already-running Steam client does not inherit ULNL's environment.
    # Only the appended argument carries the selected run through Steam.
    game.write_text(f"#!{sys.executable}\nimport os,json,sys\nprint(json.dumps({{'env':dict(os.environ),'args':sys.argv[1:]}}))\n")
    runtime.write_text('#!/bin/sh\nwhile [ "$1" != "--" ]; do shift; done\nshift\nexec "$@"\n')
    steam_runs = home / ".local/state/df-launcher/runs"
    for mode in ("save", "world", "failure"):
        run = steam_runs / ("steam-linked-" + mode)
        run.mkdir()
        (run / "steam-request").touch()
        (run / "host.log").touch()
        if mode == "save":
            (run / "requested-save").write_text(save)
        elif mode == "world":
            (run / "mods.json").write_text('{"mods":[],"world":{"simple_history":1}}')
        work = root / ("steam-linked-" + mode)
        work.mkdir()
        (work / "dfhack-config").mkdir()
        if mode == "failure":
            (work / "dfhack-config/scripts").write_text("blocked")
            (run / "requested-save").write_text(save)
        environment = dict(os.environ, HOME=str(home), DF_AMBIENCE_FIX="0", LD_PRELOAD=str(renderer))
        for key in ("DF_LAUNCHER_RUN_DIR", "DF_STEAM_OVERLAY", "DF_STEAM_RENDERER"):
            environment.pop(key, None)
        result = subprocess.run([str(binary), *runtime_command, "--ulnl-run", str(run), "ordinary argument"],
                                cwd=work, env=environment, capture_output=True)
        assert (run / "steam-started").exists()
        assert int((run / "steam-exit-code").read_text()) == result.returncode
        if mode == "failure":
            assert result.returncode != 0
            continue
        recorded = json.loads((run / "game-stdout.txt").read_text())
        assert recorded["args"] == ["ordinary argument"]
        assert str(renderer) in recorded["env"]["LD_PRELOAD"]
        if mode == "save":
            assert recorded["env"]["DF_LAUNCHER_SAVE"] == save
        else:
            assert recorded["env"]["DF_LAUNCHER_MOD_PROFILE"] == str(run / "mods.json")
    print("Steam handoff, save/world selection, overlay preservation and error completion passed")

    # Both controllers must survive composition, including an overlay preload.
    classic = library.with_name('classic-music.so')
    classic.write_bytes(library.read_bytes())
    work = root / 'classic-music'
    work.mkdir()
    (work / 'dfhack-config').mkdir()
    run = work / 'run'
    run.mkdir()
    environment = dict(os.environ, HOME=str(home), LD_PRELOAD=str(renderer))
    for key in ('DF_AMBIENCE_FIX', 'DF_CLASSIC_MUSIC_STATE'):
        environment.pop(key, None)
    result = subprocess.run([str(binary), '--capture-game', str(run), sys.executable, str(child)],
                            cwd=work, env=environment, capture_output=True, text=True, check=True)
    recorded = json.loads(result.stdout)
    assert recorded['LD_PRELOAD'] == f'{library}:{classic}:{renderer}'
    assert recorded['DF_CLASSIC_MUSIC_STATE'] == str(run / 'classic-music-state.txt')
    assert (work / 'dfhack-config/scripts/df-launcher-classic-music.lua').read_text() == (
        Path(__file__).parent.parent / 'classic-music.lua').read_text()
    print('classic music, ambience and overlay preload composition passed')
