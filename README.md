# omarchy-tv

Live IPTV desktop player in `mpv` + `uosc`, with instant dual-window Hyprland PiP swap, automatic dead-channel streak pruning/revival, and a Quickshell bar search widget for [Omarchy](https://omarchy.org).

```sh
tv                  # resume the last channel (or channel 1)
tv 12 | tv jazeera  # start on a channel number or name
tv --list [query]   # list channels
tv --check          # probe channels concurrently; --prune hides dead ones, --revive brings them back
```

While watching: `ENTER`/`c` opens the channel menu (Favorites, Recent, then categories; type to search), `0-9` jumps to a channel, `PGUP`/`PGDN` changes channel, `TAB` goes back to the previous one, `s` stars the channel (`Ctrl+S` on a menu row), `/` or `Shift+ENTER` lists every channel with search open, `-`/`+` changes volume, `m`/`M` mutes, and `r` reloads the stream. Keys are bound inside `tv.lua` so `~/.config/mpv/input.conf` and `~/.config/mpv/mpv.conf` stay untouched.

Channels are grouped under categories (`News`, `General`, `Series & Drama`, `Movies`, `Kids & Family`, `Sports`, `Documentary`, `Music & Radio`, `Religious`, `Other`) inferred from `<source> - <kind>` `group-title` attributes, with a channel banner displaying `tvg-logo` (cached in `~/.cache/tv/logos`) or initials, number, name, category, and language. Colors follow your active Omarchy theme (`~/.local/state/omarchy/current/theme/colors.toml`) live while playing.

## Two Channels at Once (PiP & Instant Swap)

`tv --pip <channel>` opens a muted, floating corner TV (`mpv-tv-pip`) alongside the main TV:
- `w` (or `Shift+ENTER` / `Shift`+click on a menu row) opens or switches the corner TV.
- `a` toggles audio between the main TV and corner TV.
- `x` (`tv --swap`) swaps the two Hyprland windows and player roles **instantly** without reopening either stream.

## Quickshell Bar Widget (`eyad.tv`)

While TV runs, the Omarchy bar widget shows the live channel: click to search every channel, browse favorites/recent, or open a channel in PiP; scroll changes channel; middle-click jumps back; right-click opens `uosc`'s channel menu.

## Signed Links (`tv-resolve`)

Streams that require short-lived tokens can keep a stable base URL in `tv.m3u` and add `tv-resolve="<manifest-or-m3u-url>"` on the `#EXTINF` line; both `tv.lua` and `tv-check` resolve a fresh signed URL on each zap, reconnect, or health check.

## Requirements

- `mpv` and `uosc` (Arch: `mpv` + `mpv-uosc`; without `uosc`, falls back to mpv's built-in playlist picker)
- `ffmpeg` (`ffprobe`) and `uv`
- Optional: Hyprland (for instant window `--swap`) and Omarchy Quickshell bar (for `eyad.tv`)

## Install

```sh
git clone https://github.com/eyadsibai/omarchy-tv.git ~/dev/omarchy-tv
~/dev/omarchy-tv/install.sh
# Optional weekly dead-channel pruning & revival timer:
systemctl --user enable --now tv-check.timer
```

`install.sh` symlinks the tools, mpv profile, systemd user units, desktop entry, and Omarchy plugin into `$HOME` (GNU Stow `stow -t ~ .` works too), and seeds `~/.config/tv/tv.m3u` from `examples/tv.m3u` if you don't already have a playlist there. Edit `~/.config/tv/tv.m3u` (or set `$TV_M3U`) with your channels — nothing overwrites your `tv.m3u`; pruned/live state lives in `${XDG_STATE_HOME:-~/.local/state}/tv/`.

Optional Hyprland window rules (`~/.config/hypr/hyprland.conf`):

```ini
windowrule = opacity 1.0 override 1.0 override, match:class ^(mpv-tv)$
windowrule = float on, pin on, size 480 270, move (monitor_w-496) 52, opacity 1.0 override 1.0 override, no_initial_focus on, match:class ^(mpv-tv-pip)$
```

## Tests

```sh
tests/parsers.sh
uv run --no-project --python '>=3.12' python -B -m unittest discover -s tests -v
```
