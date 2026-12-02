{ config, host, lib, pkgs, ... }:

let
  launcher = pkgs.callPackage ../../apps/df-launcher/package.nix { };
  x86 = if host == "air" then import pkgs.path {
    system = "x86_64-linux";
    config.allowUnfree = true;
  } else pkgs;
  # DF runs as x86_64 on both hosts, including inside book's microVM.
  ambience = x86.stdenv.mkDerivation {
    pname = "df-ambience";
    version = "53.17";
    src = ../../apps/df-launcher/ambience.c;
    dontUnpack = true;
    buildPhase = ''
      "$CC" -shared -fPIC -O2 -Wall -Wextra -Werror "$src" -o ambience.so -ldl
    '';
    installPhase = ''
      install -Dm755 ambience.so "$out/lib/ambience.so"
    '';
  };
  classicMusic = x86.stdenv.mkDerivation {
    pname = "df-classic-music";
    version = "53.17-2";
    src = ../../apps/df-launcher/classic-music.c;
    dontUnpack = true;
    buildPhase = ''
      "$CC" -shared -fPIC -O2 -Wall -Wextra -Werror "$src" -o classic-music.so -ldl
    '';
    installPhase = ''
      install -Dm755 classic-music.so "$out/lib/classic-music.so"
    '';
  };
  launchGame = pkgs.writeShellScript "df-direct-game" ''
    set -eu
    if [ "$1" = --launch-log ]; then
      export DF_LAUNCHER_RUN_DIR="$2"
      export PRESSURE_VESSEL_VERBOSE=1
      # A running Air VM can accept a command before the host caller returns.
      # Record completion where the game actually runs.
      trap 'result=$?
        printf "Launcher exited with code %s\n" "$result" > "$DF_LAUNCHER_RUN_DIR/guest-exit.pending"
        mv -T "$DF_LAUNCHER_RUN_DIR/guest-exit.pending" "$DF_LAUNCHER_RUN_DIR/launcher-exit.txt"
      ' EXIT
      shift 2
    fi
    mkdir -p "$HOME/.local/state/df-launcher"
    exec 9>"$HOME/.local/state/df-launcher/saves.lock"
    ${pkgs.util-linux}/bin/flock -n 9 || { echo "DF or save sync is already running."; exit 1; }
    cd "$1"
    shift
    if [ "$#" -eq 0 ]; then
      set -- --direct
    else
      set -- --direct-save "$1"
    fi
    # DF installs Workshop updates only beside a running client; direct launches have none.
    keep_steam=
    [ "''${DF_STEAM_OVERLAY:-0}" = 1 ] && keep_steam=--keep-steam
    ${pkgs.python3}/bin/python3 -I /home/lam/nix/apps/df-launcher/workshop.py \
      --steam ${x86.steam}/bin/steam $keep_steam \
      --log "''${DF_LAUNCHER_RUN_DIR:+$DF_LAUNCHER_RUN_DIR/steam-update.log}" 9>&- || true
    if [ "''${DF_STEAM_OVERLAY:-0}" = 1 ]; then
      # Steam must own the game process for playtime/presence and its overlay.
      # Arguments cross the already-running client's environment boundary.
      test -n "''${DF_LAUNCHER_RUN_DIR:-}" || { echo "Steam launch requires a run directory."; exit 1; }
      if [ "$1" = --direct-save ]; then
        printf %s "$2" > "$DF_LAUNCHER_RUN_DIR/requested-save"
      fi
      touch "$DF_LAUNCHER_RUN_DIR/steam-request"
      ${x86.steam}/bin/steam -silent -applaunch 975370 \
        --nosteam-dfhack --ulnl-run "$DF_LAUNCHER_RUN_DIR" \
        >"$DF_LAUNCHER_RUN_DIR/steam.log" 2>&1 9>&- &
      ready=0
      for attempt in $(seq 1 180); do
        if [ -e "$DF_LAUNCHER_RUN_DIR/steam-started" ]; then
          ready=1
          break
        fi
        sleep 1
      done
      if [ "$ready" != 1 ]; then
        rm -f "$DF_LAUNCHER_RUN_DIR/steam-request"
        echo "Steam did not hand off DF to ULNL. Check Steam login and the DF launch option."
        exit 1
      fi
      while [ ! -e "$DF_LAUNCHER_RUN_DIR/steam-exit-code" ]; do sleep 1; done
      exit "$(cat "$DF_LAUNCHER_RUN_DIR/steam-exit-code")"
    fi
    unset SteamAppId SteamGameId SteamOverlayGameId
    export DISABLE_VK_LAYER_VALVE_steam_overlay_1=1
    common=$(dirname "$PWD")
    "$HOME/.local/share/df-launcher/capture" "$@" \
      ${x86.steam.run}/bin/steam-run \
      "$common/SteamLinuxRuntime_soldier/_v2-entry-point" --verb=waitforexitandrun -- \
      "$common/SteamLinuxRuntime/scout-on-soldier-entry-point-v2" -- \
      "$PWD/dwarfort" --nosteam-dfhack
  '';
  saves = pkgs.writeShellScriptBin "df-launcher-saves" ''
    exec ${pkgs.python3}/bin/python3 /home/lam/nix/apps/df-launcher/saves.py "$@"
  '';
  runtime = lib.optionalString (host == "air") "/run/current-system/sw/bin/df-game-runtime ${pkgs.dbus}/bin/dbus-run-session -- ";
  direct = pkgs.writeShellScriptBin "df-launcher-direct" ''
    if [ "$1" != --launch-log ]; then
      exec ${runtime}${launchGame} "$@"
    fi
    run="$2"
    printf '%s\n' ${lib.escapeShellArg (if host == "air" then "Entering the Air microVM for the x86 Steam runtime." else "Entering the x86 Steam runtime.")}
    ${runtime}${launchGame} "$@"
    result=$?
    if [ "$result" -ne 0 ] && [ ! -e "$run/launcher-exit.txt" ]; then
      printf 'Launcher runtime exited with code %s\n' "$result" > "$run/host-exit.pending"
      mv -nT "$run/host-exit.pending" "$run/launcher-exit.txt"
    fi
    exit "$result"
  '';
in
{
  home.packages = [ launcher direct saves ];

  systemd.user.services.df-save-sync = {
    Unit.Description = "Synchronize Dwarf Fortress saves between top and book";
    Service = {
      Type = "oneshot";
      ExecStart = "${saves}/bin/df-launcher-saves sync";
    };
  };
  systemd.user.timers.df-save-sync = {
    Unit.Description = "Periodically synchronize Dwarf Fortress saves";
    Timer = { OnStartupSec = "2m"; OnUnitInactiveSec = "5m"; };
    Install.WantedBy = [ "timers.target" ];
  };

  # Steam's runtime sees the home directory. Keep a standalone copy there
  # so the Steam launch option stays stable across system generations.
  home.activation.installDfCapture = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    capture_dir=${lib.escapeShellArg "${config.home.homeDirectory}/.local/share/df-launcher"}
    run mkdir -p -m 700 "$capture_dir"
    if ! cmp -s "${launcher}/bin/df-launcher-capture" "$capture_dir/capture"; then
      run install -m 755 "${launcher}/bin/df-launcher-capture" "$capture_dir/capture.new"
      run mv -T "$capture_dir/capture.new" "$capture_dir/capture"
    fi
    if ! cmp -s "${ambience}/lib/ambience.so" "$capture_dir/ambience.so"; then
      run install -m 755 "${ambience}/lib/ambience.so" "$capture_dir/ambience.so.new"
      run mv -T "$capture_dir/ambience.so.new" "$capture_dir/ambience.so"
    fi
    if ! cmp -s "${classicMusic}/lib/classic-music.so" "$capture_dir/classic-music.so"; then
      run install -m 755 "${classicMusic}/lib/classic-music.so" "$capture_dir/classic-music.so.new"
      run mv -T "$capture_dir/classic-music.so.new" "$capture_dir/classic-music.so"
    fi
    installWeatherClickFix() {
      local target="$1/ulnl_weather_click_fix (1)"
      run install -Dm644 ${../../apps/df-launcher/weather-click-fix/info.txt} "$target/info.txt"
      run install -Dm644 ${../../apps/df-launcher/weather-click-fix/scripts_modactive/ulnl-weather-click-fix.lua} \
        "$target/scripts_modactive/ulnl-weather-click-fix.lua"
    }
    # Mod metadata is shared; music stays in DF's original bundled files.
    for root in "$HOME/.local/share/Bay 12 Games/Dwarf Fortress" \
      "$HOME/.local/share/Steam/steamapps/common/Dwarf Fortress"; do
      if [ -d "$root" ]; then
        installWeatherClickFix "$root/mods"
        run mkdir -p "$root/mods/ulnl_classic_music (1)"
        run install -m 644 ${../../apps/df-launcher/classic-music/info.txt} "$root/mods/ulnl_classic_music (1)/info.txt"
        # Repair our earlier rejected metadata in place; DF reserves classic* IDs.
        if [ -f "$root/mods/classic_df_music (1)/info.txt" ]; then
          run install -m 644 ${../../apps/df-launcher/classic-music/info.txt} "$root/mods/classic_df_music (1)/info.txt"
        fi
      fi
    done
    game="$HOME/.local/share/Steam/steamapps/common/Dwarf Fortress"
    if [ -d "$game" ]; then
      installWeatherClickFix "$game/data/installed_mods"
      run mkdir -p "$game/data/installed_mods/ulnl_classic_music (1)"
      run install -m 644 ${../../apps/df-launcher/classic-music/info.txt} "$game/data/installed_mods/ulnl_classic_music (1)/info.txt"
      if [ -f "$game/data/installed_mods/classic_df_music (1)/info.txt" ]; then
        run install -m 644 ${../../apps/df-launcher/classic-music/info.txt} "$game/data/installed_mods/classic_df_music (1)/info.txt"
      fi
    fi
  '';

  xdg.desktopEntries.df-launcher = {
    name = "ULNL - UltimateLazyNoobLauncher (for Dwarf Fortress)";
    genericName = "Dwarf Fortress Launcher";
    settings.Keywords = "Dwarf Fortress;DFHack;df-launcher;";
    exec = "${launcher}/bin/df-launcher";
    icon = "steam_icon_975370";
    categories = [ "Game" ];
    terminal = false;
  };
}
