# omarchy-tv

Live IPTV desktop player in `mpv` + `uosc`, with instant dual-window Hyprland PiP swap, automatic dead-channel streak pruning/revival, and a Quickshell bar search widget for [Omarchy](https://omarchy.org).

omarchy-tv ships no channels: it plays the M3U playlist you give it.

```sh
tv                  # resume the last channel (or channel 1)
tv 12 | tv jazeera  # start on a channel number or name
tv --list [query]   # list channels
tv --check          # probe channels concurrently; --prune hides dead ones, --revive brings them back
```

While watching: `ENTER`/`c` opens the channel menu (Favorites, Recent, then categories; type to search), `0-9` jumps to a channel, `PGUP`/`PGDN` changes channel, `TAB` goes back to the previous one, `s` stars the channel (`Ctrl+S` on a menu row), `/` or `Shift+ENTER` lists every channel with search open, `-`/`+` changes volume, `m`/`M` mutes, and `r` reloads the stream. Keys are bound inside the mpv script, so `~/.config/mpv/input.conf` and `~/.config/mpv/mpv.conf` stay untouched.

A channel banner shows the `tvg-logo` (cached in `~/.cache/tv/logos`) or initials, number, name, category, and language. Colors follow your active Omarchy theme (`~/.local/state/omarchy/current/theme/colors.toml`) live while playing.

## Use your own channels

Put any M3U playlist at `~/.config/tv/tv.m3u`, or point `$TV_M3U` at one. Public lists like [iptv-org](https://github.com/iptv-org/iptv) work as they are, and so do playlists from an IPTV provider. Only use streams you have the right to watch.

```m3u
#EXTM3U
#EXTINF:-1 tvg-logo="https://example.com/logo.png" group-title="News",Example News (1080p)
https://example.com/news/index.m3u8
#EXTINF:-1 group-title="Movies" http-referrer="https://example.com/",Example Movies
#EXTVLCOPT:http-user-agent=Mozilla/5.0
https://example.com/movies/index.m3u8
```

What it reads from each `#EXTINF` line:

- **Name**: the text after the comma. Commas inside quoted attributes are handled, and `(1080p)` is hidden in menus. `[Geo-blocked]` and `[Not 24/7]` become tags, and `[Not 24/7]` channels are never pruned.
- **`group-title`** picks the menu category (`News`, `General`, `Series & Drama`, `Movies`, `Kids & Family`, `Sports`, `Documentary`, `Music & Radio`, `Religious`, `Other`), by keyword. `A;B` groups use the first one.
  - Groups written as `<source> - <kind>` (for example `English - News`) are filed under the kind, and the source sets the channel's language. Map sources to languages in `~/.config/mpv/script-opts/tv.conf`:

    ```ini
    languages=english:English,extra:World,shahid:Arabic
    # For any other source; leave it out to show no language.
    default_language=Arabic
    ```
- **Headers**: mpv ignores these on its own, so they're applied per channel. They come from `http-referrer`, `http-user-agent` and `http-origin`, either as `#EXTINF` attributes or as `#EXTVLCOPT:` lines.
- **`tvg-logo`** for the banner.
- **`tv-resolve="<m3u-url>"`** is for streams that need short-lived tokens. Keep a stable base URL in your playlist. On every zap, reconnect, or health check, that URL is fetched and the line whose URL (minus `?query`) matches is played.

Nothing ever writes to your playlist. Pruned channels and the list the player plays live in `${XDG_STATE_HOME:-~/.local/state}/tv/`.

## Two Channels at Once (PiP & Instant Swap)

`tv --pip <channel>` opens a muted, floating corner TV (`mpv-tv-pip`) alongside the main TV:
- `w` (or `Shift+ENTER` / `Shift`+click on a menu row) opens or switches the corner TV.
- `a` toggles audio between the main TV and corner TV.
- `x` (`tv --swap`) swaps the two Hyprland windows and player roles **instantly** without reopening either stream. Without Hyprland's `hyprctl eval`, the two TVs swap channels instead.

## Quickshell Bar Widget (`eyad.tv`)

While TV runs, the Omarchy bar widget shows the live channel: click to search every channel, browse favorites/recent, or open a channel in PiP; scroll changes channel; middle-click jumps back; right-click opens `uosc`'s channel menu.

## Requirements

- `mpv` and `uosc` (Arch: `mpv` + `mpv-uosc`; without `uosc`, falls back to mpv's built-in playlist picker)
- `ffmpeg` (`ffprobe`), `curl` and [`uv`](https://docs.astral.sh/uv/) (runs `tv-check`, the playlist parser and channel checker)
- Optional: Hyprland (for instant window `--swap`) and the Omarchy Quickshell bar (for `eyad.tv`). Everything else works in any Wayland or X11 desktop.

## Install

### Arch Linux package

Build a pacman package from the latest release and install it:

```sh
git clone https://github.com/eyadsibai/omarchy-tv.git
cd omarchy-tv/packaging/arch && makepkg -si
mkdir -p ~/.config/tv && cp -n /usr/share/omarchy-tv/examples/tv.m3u ~/.config/tv/   # or your own playlist
tv
```

Optional: `systemctl --user enable --now tv-check.timer` for weekly dead-channel pruning. On Omarchy, add the bar widget with `ln -s /usr/share/omarchy-tv/omarchy-plugin/eyad.tv ~/.config/omarchy/plugins/`. To change the mpv profile or script, copy `/usr/share/omarchy-tv/mpv` to `~/.config/mpv/tv`; `tv` uses your copy when there is one.

### From the git checkout

```sh
git clone https://github.com/eyadsibai/omarchy-tv.git ~/dev/omarchy-tv
~/dev/omarchy-tv/install.sh
# Optional weekly dead-channel pruning & revival timer:
systemctl --user enable --now tv-check.timer
```

`install.sh` symlinks the tools, mpv profile and script, systemd user units, desktop entry, and Omarchy plugin into `$HOME`. If you don't have a playlist yet, it copies `examples/tv.m3u` to `~/.config/tv/tv.m3u`. If a file it would link is already there, it's moved aside to `<name>.bak-<timestamp>`, never overwritten. Run it again after `git pull`: it also removes links that an older version left behind. GNU Stow (`stow -t ~ .`) works too.

To remove it: `~/dev/omarchy-tv/install.sh --uninstall`. This removes the links and the timer, and keeps your playlist and state.

Optional Hyprland window rules (`~/.config/hypr/hyprland.conf`):

```ini
windowrule = opacity 1.0 override 1.0 override, match:class ^(mpv-tv)$
windowrule = float on, pin on, size 480 270, move (monitor_w-496) 52, opacity 1.0 override 1.0 override, no_initial_focus on, match:class ^(mpv-tv-pip)$
```

## How it fits together

| Part | Role |
|---|---|
| `.local/bin/tv` | Launcher: picks the channel, starts mpv, controls a running TV (`--ctl`, `--swap`, `--bar`) |
| `.local/bin/tv-check` | The playlist parser (`--dump [--json]`) and channel checker (`--prune`, `--revive`) |
| `.config/mpv/tv/tv.conf` | The `[tv]` mpv profile |
| `.config/mpv/tv/tv/` | The mpv script: `main.lua` plus modules for channels, menus, banner, playback and keys. Script options are documented in `options.lua` |
| `.config/omarchy/plugins/eyad.tv/` | The bar widget |
| `packaging/arch/` | The Arch package (`PKGBUILD`), built from the tagged GitHub release |

## Security note

`tv-check` probes streams with TLS certificate checks off (`ffprobe -tls_verify 0`), because mpv doesn't verify them either when it plays. Otherwise the checker would mark channels with broken or self-signed certificates as dead even though they play fine. Probes only read stream headers, and nothing is sent to a stream except the headers in your playlist.

## Tests

```sh
tests/parsers.sh
uv run --no-project --python '>=3.12' python -B -m unittest discover -s tests -v
```

CI also runs `shellcheck`, `ruff`, `luacheck` and a QML syntax check (`qmlformat`), and tries an install and uninstall in a scratch home. See [CHANGELOG.md](CHANGELOG.md) for releases.

## License

MIT
