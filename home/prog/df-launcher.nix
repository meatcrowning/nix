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
    if [ "''${DF_STEAM_OVERLAY:-0}" = 1 ]; then
      # The client stays in the tray; inject the renderer only at the game boundary.
      ${x86.steam}/bin/steam -silent >"''${DF_LAUNCHER_RUN_DIR:-$HOME/.local/state/df-launcher}/steam.log" 2>&1 9>&- &
      ready=0
      for attempt in $(seq 1 30); do
        if [ -r "$HOME/.steam/steam.pid" ] && kill -0 "$(cat "$HOME/.steam/steam.pid")" 2>/dev/null; then
          ready=1
          break
        fi
        sleep 1
      done
      [ "$ready" = 1 ] || { echo "Steam did not start; try again or disable the overlay."; exit 1; }
      export SteamAppId=975370 SteamGameId=975370
      export DF_STEAM_RENDERER="$HOME/.local/share/Steam/ubuntu12_64/gameoverlayrenderer.so"
    else
      unset SteamAppId SteamGameId SteamOverlayGameId
      export DISABLE_VK_LAYER_VALVE_steam_overlay_1=1
    fi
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
