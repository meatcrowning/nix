# Runs from Steam's FHS profile on every launch (sys/gme/steam.nix), so it
# survives Millennium theme updates and Steam client updates. Never fails the
# launch. Environment: JQ, SED, SHIM (readable-classes.js), SOUNDS (directory
# of real Blades dashboard sounds named after the theme's files).
steam="$HOME/.local/share/Steam"
theme="$steam/millennium/themes/Steam360-Blades"
[ -f "$theme/skin.json" ] || exit 0

# Blades plays https://steamloopback.host/sounds/x360_*.wav, which resolves
# to Steam's own steamui/sounds; nothing installs them there. The theme ships
# mostly Metro/NXE-era sounds, so genuine Blades ones replace them by name.
if [ -d "$steam/steamui/sounds" ]; then
  for wav in "$theme"/sounds/*.wav "$SOUNDS"/*.wav; do
    # Copies, not links: the webhelper's container need not see the source.
    [ -e "$wav" ] && install -m 644 -T "$wav" "$steam/steamui/sounds/${wav##*/}.x360tmp" \
      && mv -f "$steam/steamui/sounds/${wav##*/}.x360tmp" "$steam/steamui/sounds/${wav##*/}"
  done
fi

# Desktop blade switching plays the generic select sound; use the Blades
# blade-switch sound instead. No-op once applied or if upstream changes it.
"$SED" -i "/if (index === active) return;/,/const direction/ s/sound('x360_select.wav')/sound('x360_blade.wav')/" \
  "$theme/desktop.js" 2>/dev/null

# Readable class-name shim, loaded first in every window.
install -m 644 "$SHIM" "$theme/x360-readable-classes.js" 2>/dev/null
if ! "$JQ" -e 'any(.Patches[]?; .TargetJs == "x360-readable-classes.js")' \
    "$theme/skin.json" >/dev/null 2>&1; then
  tmp="$theme/skin.json.x360tmp"
  "$JQ" '.Patches = [{"MatchRegexString": ".*", "TargetJs": "x360-readable-classes.js"}] + (.Patches // [])' \
    "$theme/skin.json" > "$tmp" 2>/dev/null && mv "$tmp" "$theme/skin.json" || rm -f "$tmp"
fi
