{ config, pkgs, lib, host, ... }:

let
  # Vivaldi's proprietary H.264/AAC codecs (`vivaldi-ffmpeg-codecs`) are an
  # x86_64-only snap despite meta.platforms claiming aarch64, so they ship only
  # on x86_64. Widevine works on both: aarch64's widevine-cdm is the ChromeOS
  # CDM re-aligned for the Asahi kernel's 16K pages.
  isx86 = pkgs.stdenv.hostPlatform.isx86_64;
  airVivaldi = "${config.home.homeDirectory}/.local/bin/vivaldi";
in
{
  home.file.".local/bin/vivaldi" = lib.mkIf (host == "air") {
    executable = true;
    text = ''
      #!${pkgs.runtimeShell}
      # Plasma on book uses its default trackpad factor. Preserve the browser
      # drag distance from the old 0.1 factor with Chromium's legacy 12x gain.
      case ":''${XDG_CURRENT_DESKTOP:-}:" in
        *:KDE:*) set -- --enable-features=WaylandUnscaledTouchpadScrolling:scroll_scaling_factor/1.2 "$@" ;;
      esac
      exec ${config.home.profileDirectory}/bin/vivaldi "$@"
    '';
  };

  # Publish the canonical browser ID where launchers and Plasma pins look.
  home.file.".local/share/applications/vivaldi-stable.desktop" = lib.mkIf (host == "air") {
    text = ''
      [Desktop Entry]
      Type=Application
      Name=Vivaldi
      GenericName=Web Browser
      Exec=${airVivaldi} %U
      Icon=vivaldi
      Terminal=false
      Categories=Network;WebBrowser;
      MimeType=text/html;x-scheme-handler/http;x-scheme-handler/https;
      StartupWMClass=vivaldi-stable
      Actions=new-window;new-private-window;

      [Desktop Action new-window]
      Name=New Window
      Exec=${airVivaldi} --new-window

      [Desktop Action new-private-window]
      Name=New Private Window
      Exec=${airVivaldi} --incognito
    '';
  };

  # Existing Plasma pins and host-local browser choices keep the Flatpak ID.
  # Redirect that ID without exposing a second browser in the application menu.
  xdg.desktopEntries."com.vivaldi.Vivaldi" = lib.mkIf (host == "air") {
    name = "Vivaldi";
    exec = "${airVivaldi} %U";
    icon = "vivaldi";
    noDisplay = true;
    terminal = false;
    type = "Application";
  };

  home.packages = with pkgs; [
	lynx
  ] ++ lib.optionals isx86 [
        vivaldi-ffmpeg-codecs
        google-chrome
  ] ++ [
        qutebrowser
        firefox
  ] ++ [
        ((vivaldi.override {
          proprietaryCodecs = isx86;
          enableWidevine = true;
          # Pin the password store instead of letting Chromium guess it.
          #
          # Chromium keeps the key it encrypts cookies and saved passwords
          # with in the desktop keyring, and picks WHICH keyring slot from
          # $XDG_CURRENT_DESKTOP: a KDE session -> kwallet, folder
          # `Chrome Keys`, entry `Chrome Safe Storage`; an unknown desktop
          # (Hyprland is one) -> libsecret, or the hardcoded `peanuts` key if
          # nothing answers. A slot it finds EMPTY gets a fresh random key
          # written into it, and every blob written under the old one is then
          # undecryptable and deleted on the next start
          # (`clearing_undecryptable_passwords`).
          #
          # That is not hypothetical: on 2026-08-31 a Hyprland launch minted a
          # brand-new key at `Secret Service/Chrome Safe Storage` while 490 of
          # 685 cookies and 27 of 31 logins were still `v11` under the January
          # kwallet key. Verified by test-decryption
          # (`apps/pylib/tools/chromium-key-recover.py`): the real key is the
          # kwallet one, so name that backend and the session stops mattering.
          commandLineArgs = "--password-store=kwallet6"
            + lib.optionalString (host == "air") " --use-gl=angle --use-angle=vulkan";
        }).overrideAttrs (old: {
          # Name Nix's Honeykrisp ICD explicitly so ANGLE never falls back to
          # software rendering on book.
          postFixup = (old.postFixup or "") + lib.optionalString (host == "air") ''
            wrapProgram "$out/bin/vivaldi" \
              --set VK_DRIVER_FILES "${pkgs.mesa}/share/vulkan/icd.d/asahi_icd.aarch64.json"
          '';
          postInstall = (old.postInstall or "") + ''
            ui="$out/opt/vivaldi/resources/vivaldi"
            cp ${../../../apps/pylib/vivaldi-sidebar.js} "$ui/desktop-sidebar.js"
            cp ${../../../apps/pylib/vivaldi-global-menu.js} "$ui/desktop-global-menu.js"
            substituteInPlace "$ui/main.html" --replace-fail '<script src="bundle.js"></script>' \
              '<script src="desktop-global-menu.js"></script><script src="bundle.js"></script>'
            # Fail the package build if an upstream update changes this seam.
            substituteInPlace "$ui/bundle.js" --replace-fail \
              'getBrowserClasses=(e,t)=>{' \
              'getBrowserClasses=(e,t)=>{globalThis.desktopVivaldiMenu?.(this.context,this._onMacMenuAction,Te.Z,Ze.Z,t);'

            substituteInPlace "$ui/window.html" --replace-fail '</body>' \
              '<script src="desktop-sidebar.js"></script></body>'
            # The upstream bookmark component sums horizontal widths. In our
            # vertical layout every item must remain mounted in the scroller.
            substituteInPlace "$ui/bundle.js" --replace-fail \
              'maxWidth:Math.floor(t.clientWidth)' \
              'maxWidth:t.closest(".bookmark-bar")&&t.ownerDocument.documentElement.classList.contains("desktop-sidebar-splitter")?1e9:Math.floor(t.clientWidth)'
          '';
        }))
  ];
}
