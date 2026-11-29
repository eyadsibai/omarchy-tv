#!/usr/bin/env bash
# tv-check is the one playlist parser: the tv launcher and the mpv script both read
# playlists through it. Check that what each ends up with matches tv-check's own
# reading (number, group, name and URL of every channel), for the sample playlist,
# tests/edge.m3u and any playlists given as arguments.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
# tv builds its channel list under XDG_STATE_HOME; keep that out of the real one.
export XDG_STATE_HOME="$tmp/state"

fail=0
playlists=("$root/examples/tv.m3u" "$root/tests/edge.m3u" "$@")
for m3u in "${playlists[@]}"; do
  [[ -f "$m3u" ]] || continue
  name="$(basename "$m3u")"
  "$root/.local/bin/tv-check" --dump -p "$m3u" > "$tmp/check"
  TV_M3U="$m3u" "$root/.local/bin/tv" --dump > "$tmp/tv"
  if ! diff -u --label "$name: tv-check" --label "$name: tv" "$tmp/check" "$tmp/tv"; then
    fail=1
  fi

  # The mpv script keys channels by URL (first entry wins) and has no numbering,
  # so compare the unique group/name/url rows.
  if command -v mpv >/dev/null; then
    timeout 20 mpv --no-config --idle=yes --vo=null --ao=null --msg-level=all=error \
      --script="$root/.config/mpv/tv/tv" \
      --script-opts="tv-playlist=$m3u,tv-dump=$tmp/lua.raw,tv-health_file=$tmp/none.json"
    sort -u "$tmp/lua.raw" > "$tmp/lua"
    awk -F'\t' '!seen[$4]++ { print $2 "\t" $3 "\t" $4 }' "$tmp/check" | sort -u > "$tmp/check-rows"
    if ! diff -u --label "$name: tv-check" --label "$name: mpv script" "$tmp/check-rows" "$tmp/lua"; then
      fail=1
    fi
  else
    echo "parsers.sh: mpv not found, skipping the mpv script" >&2
  fi
done

if [ "$fail" -eq 0 ]; then echo "parsers agree"; fi
exit "$fail"
