use std::env;
use std::ffi::{OsStr, OsString};
use std::fs::{self, File, OpenOptions};
use std::io::{self, Write};
use std::os::unix::fs::{DirBuilderExt, MetadataExt};
use std::os::unix::process::ExitStatusExt;
use std::path::{Path, PathBuf};
use std::process::{self, Command, ExitStatus};
use std::thread;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

const GAME_LOGS: &[&str] = &["stdout.log", "stderr.log", "errorlog.txt", "gamelog.txt"];

fn fingerprint(path: &str) -> Option<(u64, u64, i64, i64)> {
    let info = fs::metadata(path).ok()?;
    Some((info.ino(), info.len(), info.mtime(), info.mtime_nsec()))
}

fn describe_exit(result: io::Result<ExitStatus>) -> (String, i32) {
    match result {
        Ok(status) => {
            if let Some(signal) = status.signal() {
                let core = if status.core_dumped() { " (core dumped)" } else { "" };
                (format!("Terminated by signal {signal}{core}"), 128 + signal)
            } else {
                let code = status.code().unwrap_or(1);
                (format!("Exited with code {code}"), code)
            }
        }
        Err(error) => (format!("Launch failed: {error}"), 127),
    }
}

fn oom_kills() -> Option<u64> {
    fs::read_to_string("/proc/vmstat").ok()?.lines()
        .find_map(|line| line.strip_prefix("oom_kill ")?.parse().ok())
}

fn install_activity_observer() -> io::Result<()> {
    for (path, contents) in [
        ("dfhack-config/scripts/df-launcher-ambience.lua", include_str!("ambience.lua")),
        ("dfhack-config/init/dfhack.df-launcher-ambience.init", "# Owned by Dwarf Fortress Launcher.\ndf-launcher-ambience\n"),
    ] {
        let path = Path::new(path);
        fs::create_dir_all(path.parent().unwrap())?;
        let temporary = path.with_extension("new");
        fs::write(&temporary, contents)?;
        fs::rename(temporary, path)?;
    }
    Ok(())
}

// Linux stand-ins for Workshop mods whose native parts are Windows-only.
fn install_linux_shims() -> io::Result<()> {
    for (path, contents) in [
        ("dfhack-config/scripts/internal/df-launcher/ui-policy.lua", include_str!("shims/ui-policy.lua")),
        ("dfhack-config/scripts/herald-button.lua", include_str!("shims/herald-button-ui.lua")),
        ("dfhack-config/scripts/internal/df-launcher/hover-details.lua", include_str!("shims/hover-details.lua")),
        ("dfhack-config/scripts/internal/df-launcher/toolbar.lua", include_str!("shims/toolbar.lua")),
        ("dfhack-config/scripts/dwarf-talk.lua", include_str!("shims/dwarf-talk-ui.lua")),
        ("dfhack-config/scripts/dwarf-talk-launcher.lua", include_str!("shims/dwarf-talk-launcher-ui.lua")),
        ("dfhack-config/scripts/detailed_weather.lua", include_str!("shims/detailed_weather-ui.lua")),
        ("dfhack-config/scripts/internal/dwarf-talk/compatibility.lua", include_str!("shims/dwarf-talk-compatibility.lua")),
        ("dfhack-config/scripts/df-launcher-smooth-movement.lua", include_str!("shims/smooth-movement.lua")),
        ("dfhack-config/init/onMapLoad.linux-smooth-movement.init", "# Owned by Dwarf Fortress Launcher.\ndf-launcher-smooth-movement\n"),
        // Improved Water draws the ocean waves itself; older worlds still load Flowing Waves.
        ("dfhack-config/init/onMapLoad.improved-water.init", "# Owned by Dwarf Fortress Launcher.\noverlay disable flowing_waves.waves\n"),
        // Multi-Hauling ships disabled per fort; turn it on in every fortress.
        ("dfhack-config/init/onMapLoad.multihaul.init", "# Owned by Dwarf Fortress Launcher.\n:lua if df.global.gamemode == df.game_mode.DWARF and dfhack.findScript('multihaul') then dfhack.run_command('enable', 'multihaul') end\n"),
    ] {
        let path = Path::new(path);
        if fs::read_to_string(path).ok().as_deref() == Some(contents) {
            continue;
        }
        fs::create_dir_all(path.parent().unwrap())?;
        let temporary = path.with_extension("new");
        fs::write(&temporary, contents)?;
        fs::rename(temporary, path)?;
    }
    Ok(())
}

fn install_launcher_script(name: &str, script: &str) -> io::Result<()> {
    let init = format!("# Owned by Dwarf Fortress Launcher.\n{name}\n");
    for (path, contents) in [
        (format!("dfhack-config/scripts/{name}.lua"), script),
        (format!("dfhack-config/init/dfhack.{name}.init"), &init),
    ] {
        let path = Path::new(&path);
        if fs::read_to_string(path).ok().as_deref() == Some(contents) {
            continue;
        }
        fs::create_dir_all(path.parent().unwrap())?;
        let temporary = path.with_extension(format!("{}.new", process::id()));
        fs::write(&temporary, contents)?;
        fs::rename(temporary, path)?;
    }
    Ok(())
}

fn capture_game(run: &Path, program: OsString, args: impl Iterator<Item = OsString>, save: Option<OsString>) -> io::Result<i32> {
    let mut report = File::create(run.join("game.txt"))?;
    writeln!(report, "Executable: {program:?}")?;
    writeln!(report, "LD_PRELOAD: {:?}", env::var_os("LD_PRELOAD"))?;

    if Path::new("dfhack-config").is_dir() {
        writeln!(report, "Preparing DFHack Linux mod shims")?;
        if let Err(error) = install_linux_shims() {
            writeln!(report, "Linux mod shims unavailable: {error}")?;
        }
    }
    let mute = install_launcher_script("mute-job-cancellation", include_str!("mute-job-cancellation.lua"))
        .and_then(|_| fs::write("dfhack-config/init/onMapLoad.mute-job-cancellation.init",
                               "# Owned by ULNL.\nmute-job-cancellation\n"));
    if let Err(error) = mute {
        writeln!(report, "Job-cancellation mute unavailable: {error}")?;
    }
    let oom_before = oom_kills();
    let mut command = Command::new(program);
    command.args(args);
    if let Some(save) = save {
        writeln!(report, "Preparing automatic loading for {save:?}")?;
        if let Err(error) = install_launcher_script("df-launcher-load-save", include_str!("load-save.lua")) {
            let summary = format!("Could not prepare automatic save loading: {error}");
            writeln!(report, "{summary}")?;
            fs::write(run.join("game-result.txt"), format!("Game: {summary}\n"))?;
            return Ok(1);
        }
        writeln!(report, "Requested save: {save:?}")?;
        command.env("DF_LAUNCHER_SAVE", save);
        command.env("DF_LAUNCHER_SAVE_LOG", run.join("save-load.txt"));
    } else if run.join("mods.json").is_file() {
        install_launcher_script("df-launcher-mod-profile", include_str!("mod-profile.lua"))?;
        command.env("DF_LAUNCHER_MOD_PROFILE", run.join("mods.json"));
    }
    // Steam owns overlay injection. Only the explicitly Steam-free path strips it.
    let mut game_preload = env::var("LD_PRELOAD").unwrap_or_default();
    if env::var("DF_STEAM_OVERLAY").as_deref() == Ok("0") {
        game_preload = game_preload.split([':', ' '])
            .filter(|part| !part.contains("gameoverlayrenderer.so"))
            .collect::<Vec<_>>().join(":");
    }
    if env::var("DF_STEAM_OVERLAY").as_deref() != Ok("0") {
        command.env_remove("DISABLE_VK_LAYER_VALVE_steam_overlay_1");
    }
    command.env("LD_PRELOAD", &game_preload);
    let classic = env::var_os("HOME").map(PathBuf::from)
        .map(|home| home.join(".local/share/df-launcher/classic-music.so"));
    if let Some(classic) = classic.filter(|path| path.is_file()) {
        install_launcher_script("df-launcher-classic-music", include_str!("classic-music.lua"))?;
        let mut preload = classic.into_os_string();
        if !game_preload.is_empty() {
            preload.push(":");
            preload.push(&game_preload);
        }
        game_preload = preload.to_string_lossy().into_owned();
        command.env("LD_PRELOAD", &game_preload);
        command.env("DF_CLASSIC_MUSIC_STATE", run.join("classic-music-state.txt"));
        writeln!(report, "Classic music controller preload: {preload:?}")?;
    }
    let ambience = env::var_os("HOME").map(PathBuf::from)
        .map(|home| home.join(".local/share/df-launcher/ambience.so"));
    if env::var_os("DF_AMBIENCE_FIX").as_deref() != Some(OsStr::new("0")) {
        if let Some(ambience) = ambience.filter(|path| path.is_file()) {
            let mut preload = ambience.into_os_string();
            if !game_preload.is_empty() {
                preload.push(":");
                preload.push(&game_preload);
            }
            writeln!(report, "Ambience repair preload: {preload:?}")?;
            command.env("LD_PRELOAD", preload);
            // Each run owns its observation file; stale data from another game
            // cannot turn on crowd or depot ambience in this one.
            if Path::new("dfhack-config").is_dir() {
                match install_activity_observer() {
                    Ok(()) => { command.env("DF_AMBIENCE_STATE", run.join("ambience-state.txt")); }
                    Err(error) => { writeln!(report, "Activity observer unavailable: {error}")?; }
                }
            }
        }
    }
    if run.join("host.log").is_file() {
        // The launch pane follows the runtime streams. Keep game output in
        // separate files from the point the executable starts.
        command.stdout(File::create(run.join("game-stdout.txt"))?)
            .stderr(File::create(run.join("game-stderr.txt"))?);
    }
    writeln!(report, "Starting the game executable")?;
    let result = match command.spawn() {
        Ok(mut child) => {
            writeln!(report, "Game process started (PID {})", child.id())?;
            let maps = format!("/proc/{}/maps", child.id());
            let mut overlay = None;
            let mut scans = 0;
            let result = loop {
                if let Some(status) = child.try_wait()? {
                    break Ok(status);
                }
                if run.join("kill-request").is_file() {
                    child.kill()?;
                    writeln!(report, "Force-killed the game at the launcher's request")?;
                    break child.wait();
                }
                if overlay.is_none() && scans < 40 {
                    overlay = fs::read_to_string(&maps).ok().and_then(|contents| {
                        contents.lines().find(|line| line.contains("/gameoverlayrenderer.so")).map(str::to_owned)
                    });
                    scans += 1;
                }
                thread::sleep(Duration::from_millis(100));
            };
            if let Some(mapping) = overlay {
                writeln!(report, "Overlay mapped: {mapping}")?;
            } else {
                writeln!(report, "Overlay mapping was not observed during startup")?;
            }
            result
        }
        Err(error) => Err(error),
    };
    let (summary, code) = describe_exit(result);
    writeln!(report, "Game: {summary}")?;
    if let (Some(before), Some(after)) = (oom_before, oom_kills()) {
        writeln!(report, "System OOM kills during game: {}", after.saturating_sub(before))?;
    }
    fs::write(run.join("game-result.txt"), format!("Game: {summary}\n"))?;
    Ok(code)
}

// The Steam client can outlive its dispatch command. Report completion even if
// setup fails, so ULNL releases its save lock and restores the launch controls.
struct SteamCompletion {
    run: PathBuf,
    code: i32,
}
impl Drop for SteamCompletion {
    fn drop(&mut self) {
        let pending = self.run.join("steam-exit-code.pending");
        if fs::write(&pending, format!("{}\n", self.code)).is_ok() {
            let _ = fs::rename(pending, self.run.join("steam-exit-code"));
        }
    }
}

fn capture() -> io::Result<i32> {
    let mut args = env::args_os().skip(1);
    let mut program = args.next().ok_or_else(|| {
        io::Error::new(io::ErrorKind::InvalidInput, "expected Steam's %command%")
    })?;
    if program == "--capture-game" {
        let run = args.next().ok_or(io::ErrorKind::InvalidInput)?;
        let mut executable = args.next().ok_or(io::ErrorKind::InvalidInput)?;
        let save = if executable == "--load-save" {
            let save = args.next().ok_or(io::ErrorKind::InvalidInput)?;
            executable = args.next().ok_or(io::ErrorKind::InvalidInput)?;
            Some(save)
        } else {
            None
        };
        return capture_game(Path::new(&run), executable, args, save);
    }
    let mut save = if program == "--direct-save" {
        Some(args.next().ok_or(io::ErrorKind::InvalidInput)?)
    } else {
        None
    };
    let direct = program == "--direct" || save.is_some();
    if direct {
        program = args.next().ok_or(io::ErrorKind::InvalidInput)?;
    }
    let runner = if direct { "Game runtime" } else { "Steam command" };
    let mut args: Vec<_> = args.collect();
    let home = env::var_os("HOME").ok_or(io::ErrorKind::NotFound)?;
    // Use the same home-relative path in Steam's runtime and on the desktop.
    let runs = PathBuf::from(home).join(".local/state/df-launcher/runs");
    fs::DirBuilder::new().recursive(true).mode(0o700).create(&runs)?;
    let steam_run = if let Some(index) = args.iter().position(|arg| arg == "--ulnl-run") {
        let path = args.get(index + 1).ok_or(io::ErrorKind::InvalidInput)?;
        let path = fs::canonicalize(path)?;
        if path.parent() != Some(fs::canonicalize(&runs)?.as_path())
            || !path.join("steam-request").is_file()
            || path.join("steam-started").exists()
        {
            return Err(io::Error::new(io::ErrorKind::InvalidInput, "invalid ULNL Steam run"));
        }
        args.drain(index..index + 2);
        Some(path)
    } else {
        None
    };
    if let Some(run) = &steam_run {
        OpenOptions::new().write(true).create_new(true).open(run.join("steam-started"))?;
    }
    let mut completion = steam_run.as_ref().map(|run| SteamCompletion { run: run.clone(), code: 1 });
    if let Some(run) = &steam_run {
        save = match fs::read_to_string(run.join("requested-save")) {
            Ok(name) => Some(OsString::from(name)),
            Err(error) if error.kind() == io::ErrorKind::NotFound => None,
            Err(error) => return Err(error),
        };
    }
    let run = if let Some(path) = steam_run {
        path
    } else if let Some(path) = env::var_os("DF_LAUNCHER_RUN_DIR").filter(|_| direct) {
        PathBuf::from(path)
    } else {
        let timestamp = SystemTime::now().duration_since(UNIX_EPOCH).map_err(io::Error::other)?;
        let run = runs.join(format!("{:010}.{:09}-{}", timestamp.as_secs(), timestamp.subsec_nanos(), process::id()));
        fs::DirBuilder::new().mode(0o700).create(&run)?;
        run
    };
    let mut report = File::create(run.join("run.txt"))?;
    writeln!(report, "Working directory: {}", env::current_dir()?.display())?;
    writeln!(report, "Command: {program:?}")?;
    let before: Vec<_> = GAME_LOGS.iter().map(|name| fingerprint(name)).collect();
    // Steam's reaper can return success after the game exits on a signal.
    // Leave all runtime arguments in place and wrap the game at its own boundary.
    let game = args.iter().enumerate().find(|(index, argument)| {
        *index > 0 && args[*index - 1] == "--"
            && Path::new(argument).file_name() == Some(OsStr::new("dwarfort"))
    }).map(|(index, _)| index);
    let direct_game = Path::new(&program).file_name() == Some(OsStr::new("dwarfort"));
    if let Some(index) = game.or(direct_game.then_some(0)) {
        let capture = env::current_exe()?.into_os_string();
        let mut wrapper = vec![OsString::from("--capture-game"), run.clone().into_os_string()];
        if let Some(save) = save {
            wrapper.extend([OsString::from("--load-save"), save]);
        }
        if direct_game {
            wrapper.push(std::mem::replace(&mut program, capture));
        } else {
            wrapper.insert(0, capture);
        }
        args.splice(index..index, wrapper);
    }
    writeln!(report, "Runtime arguments: {args:?}")?;
    let result = Command::new(program)
        .args(args)
        .stdout(File::create(run.join("process-stdout.txt"))?)
        .stderr(File::create(run.join("process-stderr.txt"))?)
        .status();
    let (summary, code) = describe_exit(result);
    writeln!(report, "{runner}: {summary}")?;
    let summary = if direct_game || game.is_some() {
        fs::read_to_string(run.join("game-result.txt"))
            .unwrap_or_else(|_| format!("Game exit unavailable. {runner}: {summary}"))
            .trim_end().to_owned()
    } else {
        format!("{runner}: {summary}")
    };
    for (name, previous) in GAME_LOGS.iter().zip(before) {
        let current = fingerprint(name);
        if current.is_some() && current != previous {
            if let Err(error) = fs::copy(name, run.join(name)) {
                writeln!(report, "Could not archive {name}: {error}")?;
            }
        }
    }
    fs::write(run.join("result.pending"), format!("{summary}\n"))?;
    fs::rename(run.join("result.pending"), run.join("result.txt"))?;
    if let Some(completion) = &mut completion {
        completion.code = code;
    }
    Ok(code)
}

fn main() {
    match capture() {
        Ok(code) => process::exit(code),
        Err(error) => {
            eprintln!("Dwarf Fortress capture: {error}");
            process::exit(1);
        }
    }
}
