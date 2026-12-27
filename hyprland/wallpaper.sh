# Shows the wallpaper picked in Wallpaper Workshop, the same setting the GNOME
# extension reads, through skwd-paper's own layer-shell output. Nothing picked:
# the login wallpaper stays.
key=/de/lucsoft/wpebg/item
data=${XDG_DATA_HOME:-$HOME/.local/share}

for root in "$data/wpebg/steamcmd/wallpaper_engine" "$data/Steam/steamapps/common/wallpaper_engine"; do
  if [ -d "$root/assets" ]; then
    export SKWD_WE_ASSETS=$root/assets
    break
  fi
done

show() {
  local item
  item=$(dconf read "$key")
  item=${item#\'}
  item=${item%\'}
  if [ -z "$item" ]; then
    for item in /var/lib/liquid-greeter/workshop/wallpaper.webm /var/lib/liquid-greeter/wallpaper.webm; do
      [ -r "$item" ] && break
    done
  fi
  # Web wallpapers need a browser, which skwd-paper is not.
  skwd-paper-v2 apply ALL "$item" --mute true --transition ||
    notify-send --icon=preferences-desktop-wallpaper-symbolic "Wallpaper" "Cannot show $(basename "$item") in Hyprland"
}

show
dconf watch "$key" | while read -r line; do
  case $line in \'*) show ;; esac
done
