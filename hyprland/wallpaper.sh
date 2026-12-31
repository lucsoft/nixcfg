# Shows the wallpaper picked in Wallpaper Workshop, the same setting the GNOME
# extension reads, through skwd-paper's own layer-shell output. Nothing picked:
# the login wallpaper stays.
key=/de/lucsoft/wpebg/item
data=${XDG_DATA_HOME:-$HOME/.local/share}
assets=

for root in "$data/wpebg/steamcmd/wallpaper_engine" "$data/Steam/steamapps/common/wallpaper_engine"; do
  if [ -d "$root/assets" ]; then
    assets=$root/assets
    break
  fi
done

show() {
  local item kind=video
  item=$(dconf read "$key")
  item=${item#\'}
  item=${item%\'}
  if [ -z "$item" ]; then
    for item in /var/lib/liquid-greeter/workshop/wallpaper.webm /var/lib/liquid-greeter/wallpaper.webm; do
      [ -r "$item" ] && break
    done
  fi
  [ -d "$item" ] && kind=we
  # The assets directory only fits in a manifest, and a policy needs
  # replace_all. Web wallpapers need a browser, which skwd-paper is not.
  jq -n --arg kind "$kind" --arg path "$item" --arg assets "$assets" '{
    assignments: [{ outputs: ["*"], source: { $kind, $path }, mute: true, transition: {} }],
    replace_all: true
  } + if $assets == "" then {} else { policy: { scene: { assets_dir: $assets } } } end' |
    skwd-paper-v2 apply --manifest - ||
    notify-send --icon=preferences-desktop-wallpaper-symbolic "Wallpaper" "Cannot show $(basename "$item") in Hyprland"
}

show
dconf watch "$key" | while read -r line; do
  case $line in \'*) show ;; esac
done
