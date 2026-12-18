# victory-bench: one run of the title, the same way each time, and the frame
# times of the world from its log. `$victory` (the wrapper) is set above.
#
#   victory-bench [--seconds N] [--warmup N] [--label TEXT]
#   victory-bench --save-snapshot   # the saves as they are now become the benchmark's
#
# Settings for the run are passed as the wrapper's are: VICTORY_X=1 victory-bench.

state="${XDG_DATA_HOME:-$HOME/.local/share}/victory"
exe="${VICTORY_BENCH_EXE:-$HOME/xbox-game/game_scarlett_master.exe}"
data="$state/prefix/drive_c/users/$USER/AppData/Local/victory/data/7952987A"
snapshot="$state/bench-saves"
seconds=330
warmup=60
label=""

while [ $# -gt 0 ]; do
  case "$1" in
    --seconds) seconds="$2"; shift 2 ;;
    --warmup) warmup="$2"; shift 2 ;;
    --label) label="$2"; shift 2 ;;
    --save-snapshot)
      rm -rf "$snapshot"
      cp -a "$data/saves" "$snapshot"
      echo "benchmark saves taken from $data/saves"
      exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

game() { pgrep -f '^/nix/store/[^ ]*victory\.exe run' || true; }
if [ -n "$(game)" ]; then
  echo "the title is running already; end it first" >&2
  exit 1
fi
while pgrep -x wineserver >/dev/null; do sleep 1; done

# The settings asked for, before the wrapper adds its own.
asked="$(env | { grep '^VICTORY_' || true; } | sort | tr '\n' ' ')"
mkdir -p "$state/bench-logs"
stamp="$(date +%Y%m%d-%H%M%S)"
log="$state/bench-logs/$stamp.log"

# The benchmark's saves in place of the player's, given back at the end.
# Only ever done once, and only while saves.player is there: stop used to
# run twice on an interrupt (its trap and then EXIT), and the second time
# deleted the player's saves it had just put back.
restore() {
  [ -d "$data/saves.player" ] || return 0
  rm -rf "$data/saves"
  mv "$data/saves.player" "$data/saves"
}
# A run cut off before it gave them back: those are the player's.
restore
if [ -d "$snapshot" ]; then
  mv "$data/saves" "$data/saves.player"
  cp -a "$snapshot" "$data/saves"
fi
stop() {
  trap - EXIT INT TERM
  for p in $(game); do kill "$p" 2>/dev/null || true; done
  while pgrep -x wineserver >/dev/null; do sleep 1; done
  restore
}
trap stop EXIT
trap 'exit 130' INT TERM

since="$(date '+%Y-%m-%d %H:%M:%S')"
echo "run $stamp: ${seconds} s, log $log"
(cd "$(dirname "$exe")" && setsid "$victory" run "$exe" --execute >"$log" 2>&1 &)
end=$((SECONDS + seconds))
sleep 10
while [ $SECONDS -lt "$end" ] && [ -n "$(game)" ]; do sleep 5; done
ended_early=no
[ -z "$(game)" ] && ended_early=yes
stop
trap - EXIT INT TERM

faults="$(journalctl -k --since "$since" --no-pager 2>/dev/null | grep -c -E 'page fault|ring .* timeout' || true)"

# Frame lines of the world (500 draws or more), from `warmup` s after the first.
sed 's/\x1b\[[0-9;]*m//g' "$log" | awk -v warmup="$warmup" '
  function secs(ts,  t) { split(substr(ts, 12, 12), t, ":"); return t[1] * 3600 + t[2] * 60 + t[3] }
  / victory_gpu::host: [0-9.]+ fps, [0-9.]+ ms\/frame/ {
    match($0, /[0-9.]+ ms\/frame/); ms = substr($0, RSTART, RLENGTH) + 0
    match($0, /\([0-9.]+ preparing/); prep = substr($0, RSTART + 1, RLENGTH) + 0
    match($0, /; [0-9.]+ copying back/); back = substr($0, RSTART + 2, RLENGTH) + 0
    match($0, /, [0-9]+ draws\/frame/); draws = substr($0, RSTART + 2, RLENGTH) + 0
    if (draws < 500) next
    t = secs($1)
    if (world == "") world = t
    if (t - world < warmup) next
    n++; f[n] = ms; sp += prep; sb += back
  }
  / thread [0-9]+ submitted / && /waiting for the submission lock/ {
    match($0, /[0-9.]+ ms waiting for the submission lock/); lock += substr($0, RSTART, RLENGTH); nl++
  }
  /the card about [0-9]+% busy/ { match($0, /about [0-9]+%/); busy += substr($0, RSTART + 6, RLENGTH - 7); nb++ }
  /the card.s own: budget/ { match($0, /in use [0-9]+ MB/); v = substr($0, RSTART + 7, RLENGTH - 10) + 0; if (v > vram) vram = v }
  /device removed|host GPU failure/ { removed = 1 }
  END {
    if (n == 0) { print "none"; exit }
    for (i = 2; i <= n; i++) { x = f[i]; j = i - 1; while (j > 0 && f[j] > x) { f[j + 1] = f[j]; j-- } f[j + 1] = x }
    p = int(n * 0.9 + 0.5); if (p < 1) p = 1
    printf "%d\t%.1f\t%.1f\t%.1f\t%.1f\t%.1f\t%d\t%d\t%s\n", n, f[int((n + 1) / 2)], f[p], \
      sp / n, sb / n, nl ? lock / nl : 0, nb ? busy / nb : 0, vram, removed ? "yes" : "no"
  }' >"$log.result"

result="$(cat "$log.result")"
if [ "$result" = none ]; then
  echo "no frame of the world in the measured time (ended early: $ended_early); see $log" >&2
  exit 1
fi
IFS=$'\t' read -r frames median p90 prep back lock busy vram removed <<<"$result"
build="$(readlink -f "$victory")"

echo "samples    $frames frame-time lines (from ${warmup} s after the world was entered)"
echo "frame      median ${median} ms ($(awk -v m="$median" 'BEGIN { printf "%.1f", 1000 / m }') fps), p90 ${p90} ms"
echo "preparing  ${prep} ms   copying back ${back} ms   lock ${lock} ms   card ${busy} % busy"
echo "VRAM       ${vram} MB at most   device removed: $removed   kernel faults/hangs: $faults   ended early: $ended_early"
echo "settings   ${asked:-(defaults)}"

tsv="$state/bench.tsv"
[ -f "$tsv" ] || printf 'date\tlabel\tmedian_ms\tp90_ms\tfps\tprep_ms\tback_ms\tlock_ms\tcard_busy\tvram_mb\tframes\tremoved\tfaults\tsnapshot\tsettings\tbuild\n' >"$tsv"
printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
  "$stamp" "$label" "$median" "$p90" "$(awk -v m="$median" 'BEGIN { printf "%.1f", 1000 / m }')" \
  "$prep" "$back" "$lock" "$busy" "$vram" "$frames" "$removed" "$faults" \
  "$([ -d "$snapshot" ] && echo yes || echo no)" "$asked" "$build" >>"$tsv"
echo "written to $tsv"
