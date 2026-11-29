#!/usr/bin/env bash
set -euo pipefail

src=$(cd "$(dirname "$0")" && pwd)

link_file() {
  local rel="$1"
  mkdir -p "$(dirname "$HOME/$rel")"
  ln -sfn "$src/$rel" "$HOME/$rel"
}

while IFS= read -r rel; do
  link_file "$rel"
done < <(cd "$src" && find .local .config -type f | LC_ALL=C sort)

m3u="${XDG_CONFIG_HOME:-$HOME/.config}/tv/tv.m3u"
if [[ ! -e $m3u ]]; then
  mkdir -p "$(dirname "$m3u")"
  cp "$src/examples/tv.m3u" "$m3u"
  echo "Created sample playlist at $m3u (replace with your own M3U channels)"
fi

if command -v systemctl >/dev/null 2>&1; then
  systemctl --user daemon-reload >/dev/null 2>&1 || true
fi
if command -v omarchy-restart-shell >/dev/null 2>&1; then
  omarchy-restart-shell
fi
echo "Installed omarchy-tv into $HOME"
