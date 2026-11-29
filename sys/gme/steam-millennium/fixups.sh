# Runs from Steam's FHS profile on every launch (sys/gme/steam.nix), so it
# survives Millennium theme updates and Steam client updates. Never fails the
# launch. Arguments: <jq> <readable-classes.js>
jq=$1 shim=$2
steam="$HOME/.local/share/Steam"
theme="$steam/millennium/themes/Steam360-Blades"
[ -f "$theme/skin.json" ] || exit 0

# Blades plays https://steamloopback.host/sounds/x360_*.wav, which resolves
# to Steam's own steamui/sounds; nothing installs them there.
if [ -d "$theme/sounds" ] && [ -d "$steam/steamui/sounds" ]; then
  for wav in "$theme"/sounds/*.wav; do
    [ -e "$wav" ] && ln -sfn "$wav" "$steam/steamui/sounds/${wav##*/}"
  done
fi

# Readable class-name shim, loaded first in every window.
install -m 644 "$shim" "$theme/x360-readable-classes.js" 2>/dev/null
if ! "$jq" -e 'any(.Patches[]?; .TargetJs == "x360-readable-classes.js")' \
    "$theme/skin.json" >/dev/null 2>&1; then
  tmp="$theme/skin.json.x360tmp"
  "$jq" '.Patches = [{"MatchRegexString": ".*", "TargetJs": "x360-readable-classes.js"}] + (.Patches // [])' \
    "$theme/skin.json" > "$tmp" 2>/dev/null && mv "$tmp" "$theme/skin.json" || rm -f "$tmp"
fi
