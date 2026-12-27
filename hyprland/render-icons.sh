# glass-render-icons <cache directory> <icon name>...
cache=$1
shift
mkdir -p "$cache"
IFS=: read -ra data <<< "$HOME/.local/share:${XDG_DATA_DIRS:-}"

for name in "$@"; do
  [[ $name =~ ^[A-Za-z0-9._-]+$ ]] || continue
  for dir in "${data[@]}"; do
    for theme in hicolor Adwaita; do
      svg=$dir/icons/$theme/scalable/apps/$name.svg
      [ -e "$svg" ] || continue
      # The store has no useful mtimes, so the resolved path is the version.
      source=$(readlink -f "$svg")
      if [ "$(cat "$cache/$name.source" 2>/dev/null)" != "$source" ]; then
        rsvg-convert -w 256 -h 256 --keep-aspect-ratio "$source" -o "$cache/$name.png" || continue 3
        printf '%s' "$source" > "$cache/$name.source"
      fi
      printf '%s\n' "$name"
      continue 3
    done
  done
  # Sizes hicolor's index does not list, which Qt never looks in.
  for dir in "${data[@]}"; do
    png=$dir/icons/hicolor/1024x1024/apps/$name.png
    [ -e "$png" ] || continue
    ln -sfn "$(readlink -f "$png")" "$cache/$name.png"
    printf '%s\n' "$name"
    continue 2
  done
done
printf -- '--\n'
