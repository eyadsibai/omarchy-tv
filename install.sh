#!/usr/bin/env bash
# install.sh — symlink omarchy-tv into $HOME.
#
#   ./install.sh               link every file under .local/ and .config/ into $HOME
#   ./install.sh --uninstall   remove those links (your playlist and state stay)
#   --no-restart               don't restart the Omarchy shell afterwards
#
# A file already at a link's place that isn't one of ours is moved aside to
# <name>.bak-<timestamp> first, never overwritten. Links left behind by an older
# version (files that have since moved or gone) are removed.
set -euo pipefail

src=$(cd "$(dirname "$0")" && pwd)
mode=install
restart=1
for arg in "$@"; do
  case "$arg" in
    --uninstall) mode=uninstall ;;
    --no-restart) restart="" ;;
    -h|--help) sed -n '2,/^set /p' "$0" | sed -e '$d' -e 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "install.sh: unknown option $arg (see --help)" >&2; exit 2 ;;
  esac
done

# Every link in $HOME that points into this checkout: absolute ones (ours) and
# relative ones (GNU Stow's), including links to files that have since gone.
real_src=$(readlink -m "$src")
our_links() {
  local link
  while IFS= read -r -d '' link; do
    case "$(readlink -m "$link")" in "$real_src"/*) printf '%s\n' "$link" ;; esac
  done < <(find "$HOME/.local" "$HOME/.config" -type l -print0 2>/dev/null || true)
}

if [ "$mode" = uninstall ]; then
  if command -v systemctl >/dev/null 2>&1; then
    systemctl --user disable --now tv-check.timer >/dev/null 2>&1 || true
  fi
  n=0
  while IFS= read -r link; do
    [ -n "$link" ] || continue
    rm -f "$link"; n=$((n + 1))
  done < <(our_links)
  if command -v systemctl >/dev/null 2>&1; then
    systemctl --user daemon-reload >/dev/null 2>&1 || true
  fi
  if [ -n "$restart" ] && command -v omarchy-restart-shell >/dev/null 2>&1; then
    omarchy-restart-shell
  fi
  echo "Removed $n omarchy-tv links from $HOME (your playlist and ${XDG_STATE_HOME:-~/.local/state}/tv are kept)"
  exit 0
fi

stamp=$(date +%Y%m%d-%H%M%S)

link_file() {
  local rel="$1" target="$HOME/$1"
  if [ -L "$target" ] && [ "$(readlink "$target")" = "$src/$rel" ]; then
    return 0
  fi
  mkdir -p "$(dirname "$target")"
  if [ -e "$target" ] || [ -L "$target" ]; then
    mv "$target" "$target.bak-$stamp"
    echo "Moved your existing $target to $target.bak-$stamp"
  fi
  ln -s "$src/$rel" "$target"
}

# Stale links from an older layout (e.g. ~/.config/mpv/tv/tv.lua).
while IFS= read -r link; do
  if [ -n "$link" ] && [ ! -e "$link" ]; then rm -f "$link"; fi
done < <(our_links)

while IFS= read -r rel; do
  link_file "$rel"
done < <(cd "$src" && find .local .config -type f | LC_ALL=C sort)

m3u="${TV_M3U:-${XDG_CONFIG_HOME:-$HOME/.config}/tv/tv.m3u}"
if [[ ! -e $m3u ]]; then
  mkdir -p "$(dirname "$m3u")"
  cp "$src/examples/tv.m3u" "$m3u"
  echo "Created sample playlist at $m3u (replace with your own M3U channels)"
fi

if command -v systemctl >/dev/null 2>&1; then
  systemctl --user daemon-reload >/dev/null 2>&1 || true
fi
if [ -n "$restart" ] && command -v omarchy-restart-shell >/dev/null 2>&1; then
  omarchy-restart-shell
fi
echo "Installed omarchy-tv into $HOME"
