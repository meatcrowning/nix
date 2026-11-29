{ config, lib, pkgs, user, ... }:

let
  # Theme folder name matches what Millennium's store installer creates, so
  # its update checker adopts the seeded copy.
  themeName = "Steam360-Blades";
  blades = pkgs.fetchFromGitHub {
    owner = "OHHIM";
    repo = "Steam360-Blades";
    rev = "c413b73e9b943dd3ad4aa258d3939258d0b04361";
    hash = "sha256-utArYIiPIcuFZicO6aNqzMGXfd3SL0EqXi1KUmFungY=";
  };
  configSeed = pkgs.writeText "millennium-config.json" (builtins.toJSON {
    themes = { activeTheme = themeName; allowedStyles = true; allowedScripts = true; };
  });
in
{
  # One switch for Steam's theming stack. "decky" restores the previous Big
  # Picture setup (steam-themes.nix) and the KDE palette bridge
  # (steam-colors.nix); "millennium" loads Millennium (steam.nix) with
  # Xbox 360 Blades.
  options.gme.steamTheme = lib.mkOption {
    type = lib.types.enum [ "millennium" "decky" ];
    default = "millennium";
    description = "Which Steam client theming stack is active on top.";
  };

  # Seed a mutable copy once so Millennium can update it and keep option
  # edits; select it only when Millennium has no config yet.
  config = lib.mkIf (config.gme.steamTheme == "millennium") {
    home-manager.users.${user} = { lib, ... }: {
      home.activation.seedMillenniumTheme = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        themes="$HOME/.local/share/Steam/millennium/themes"
        if [ ! -e "$themes/${themeName}" ]; then
          run mkdir -p "$themes"
          run cp -R ${blades} "$themes/${themeName}"
          run chmod -R u+w "$themes/${themeName}"
        fi
        conf="''${XDG_CONFIG_HOME:-$HOME/.config}/millennium/config.json"
        if [ ! -e "$conf" ]; then
          run install -Dm644 ${configSeed} "$conf"
        fi
      '';
    };
  };
}
