{ config, lib, pkgs, inputs, ... }:

let
  base = pkgs.steam.override {
    buildFHSEnv = args: pkgs.buildFHSEnv (args // {
      extraBuildCommands = (args.extraBuildCommands or "") + ''
        # Closure dependencies can bring Unity's read-only Ubuntu config
        # into /etc. The container initializer must generate its own file.
        rm -f "$out/etc/ld.so.conf"
        # Unity's empty resolver file otherwise shadows the host DNS config
        # in Steam and pressure-vessel, causing WebHelper error -105.
        rm -f "$out/etc/resolv.conf"
      '';
    });
  };
  millennium = inputs.millennium.packages.${pkgs.stdenv.hostPlatform.system}.millennium;
  # Blades sounds and the readable class-name shim (steam-millennium/).
  bladesFixups = pkgs.writeShellScript "steam-blades-fixups" ''
    ${builtins.readFile ./steam-millennium/fixups.sh}
  '';
  # Mirrors Millennium's packages/nix/steam.nix: Steam's bootstrap loads the
  # hook through libXtst.so.6 shims refreshed on every launch.
  withMillennium = base.override (prev: {
    extraLibraries = p:
      [ millennium pkgs.pkgsi686Linux.openssl pkgs.openssl ]
      ++ (if prev ? extraLibraries then prev.extraLibraries p else [ ]);
    extraEnv = (prev.extraEnv or { }) // {
      MILLENNIUM_RUNTIME_PATH = "${millennium}/lib/libmillennium_x86.so";
      MILLENNIUM_RUNTIME_PATH_X64 = "${millennium}/lib/libmillennium_x64.so";
    } // lib.optionalAttrs (config.time.timeZone != null) {
      # Under Millennium's pressure-vessel wrapper the container's
      # /etc/localtime loses the zone name; CEF then reports "Etc/Unknown"
      # and Settings > Interface crashes in Intl.DateTimeFormat.
      TZ = config.time.timeZone;
    };
    extraProfile = ''
      ln -sf ${millennium}/lib/libmillennium_bootstrap_x86.so "$HOME/.local/share/Steam/ubuntu12_32/libXtst.so.6"
      ln -sf ${millennium}/lib/libmillennium_bootstrap_hhx64.so "$HOME/.local/share/Steam/ubuntu12_64/libXtst.so.6"
      mkdir -p "$HOME/.local/share/Steam/steamrt64"
      ln -sf ${millennium}/lib/libmillennium_bootstrap_x64.so "$HOME/.local/share/Steam/steamrt64/libXtst.so.6"
      ${bladesFixups} ${pkgs.jq}/bin/jq ${./steam-millennium/readable-classes.js} || true
    '' + (prev.extraProfile or "");
  });
in
{
  programs.steam = {
    enable = true;
    # gme.steamTheme lives in steam-millennium.nix.
    package = if config.gme.steamTheme == "millennium" then withMillennium else base;
    remotePlay.openFirewall = true;
    # dedicatedServer stays closed: hosting a Source dedicated server (27015)
    # isn't something this desktop does, and every steam openFirewall flag opens
    # its ports on ALL interfaces (incl. tailscale0), unlike the rest of the box.
    dedicatedServer.openFirewall = false;
    localNetworkGameTransfers.openFirewall = true;
  };
}
