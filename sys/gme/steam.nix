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
  # Genuine Blades dashboard sounds (Helljumper's DeckThemes pack), renamed to
  # the files the Blades theme plays; x360_key and x360_launch stay the
  # theme's own (launch is already the Blades 3rd-level open).
  bladesSoundPack = pkgs.fetchurl {
    url = "https://api.deckthemes.com/blobs/85a43a40-acbe-4994-92a3-9eaa7ebaf1c9";
    hash = "sha256-3O4tDebPeODTUX1ihTFiJ57kcKAA9aanj2VVsUC614s=";
  };
  bladesSounds = pkgs.runCommand "xbox360-blades-sounds" { nativeBuildInputs = [ pkgs.unzip ]; } ''
    unzip -q ${bladesSoundPack}
    src="Xbox 360 Blades Dash UI"
    mkdir "$out"
    while read -r from to; do cp "$src/$from" "$out/$to"; done <<'EOF'
    btn_Focus.wav x360_focus.wav
    btn_Select.wav x360_select.wav
    btn_Back.wav x360_back.wav
    btn_InactiveSelect.wav x360_inactive.wav
    HUD_open.wav x360_guide_open.wav
    HUD_close.wav x360_guide_close.wav
    NotifyPopup.wav x360_notify.wav
    NotifyPopup.wav nxe_unlock.wav
    dash_BladeSwitch_1.wav x360_blade.wav
    EOF
  '';
  # Blades sounds and the readable class-name shim (steam-millennium/).
  bladesFixups = pkgs.writeShellScript "steam-blades-fixups" ''
    export JQ=${pkgs.jq}/bin/jq SED=${pkgs.gnused}/bin/sed \
      SHIM=${./steam-millennium/readable-classes.js} SOUNDS=${bladesSounds}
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
      ${bladesFixups} || true
    '' + (prev.extraProfile or "");
  });
in
{
  environment.systemPackages = [
    (lib.hiPrio (pkgs.writeShellScriptBin "steam" ''
      exec ${pkgs.python3.withPackages (p: [ p.pyudev ])}/bin/python ${./steam-session.py} \
        ${config.programs.steam.package}/bin/steam ${pkgs.gamescope}/bin/gamescope \
        ${pkgs.procps}/bin/pgrep ${pkgs.xorg.xrandr}/bin/xrandr "$@"
    ''))
  ];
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
