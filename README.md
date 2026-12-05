# omarchy-tv

Live IPTV desktop player in `mpv` + `uosc`, with what's on from your playlist's programme guide, instant dual-window Hyprland PiP swap, automatic dead-channel streak pruning/revival, and a Quickshell bar search widget for [Omarchy](https://omarchy.org) 4.6+.

omarchy-tv ships no channels: it plays the M3U playlist you give it.

```sh
tv                  # resume the last channel (or channel 1)
tv 12 | tv jazeera  # start on a channel number or name
tv --list [query]   # list channels
tv --check          # probe channels concurrently; --prune hides dead ones, --revive brings them back
tv --epg            # fetch the programme guide now (it's otherwise refreshed in the background)
tv --toggle         # for a hotkey: channel search in the bar while TV runs, else start TV
```

While watching: `ENTER`/`c` opens the channel menu (Favorites, Recent, then categories; type to search), `0-9` jumps to a channel, `PGUP`/`PGDN` changes channel, `TAB` goes back to the previous one, `s` stars the channel (`Ctrl+S` on a menu row), `/` or `Shift+ENTER` lists every channel with search open, `-`/`+` changes volume, `m`/`M` mutes, and `r` reloads the stream. Keys are bound inside the mpv script, so `~/.config/mpv/input.conf` and `~/.config/mpv/mpv.conf` stay untouched.

A channel banner shows the `tvg-logo` (cached in `~/.cache/tv/logos`) or initials, number, name, category, and language, and, when the playlist has a guide, what's on with how far through it is and what's next. Colors follow your active Omarchy theme (`~/.local/state/omarchy/current/theme/colors.toml`) live while playing.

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
- **`tvg-id`** (and the channel name, as a fallback) matches the channel in the programme guide; see below.
- **`tv-resolve="<m3u-url>"`** is for streams that need short-lived tokens. Keep a stable base URL in your playlist. On every zap, reconnect, or health check, that URL is fetched and the line whose URL (minus `?query`) matches is played.

Nothing ever writes to your playlist. Pruned channels and the list the player plays live in `${XDG_STATE_HOME:-~/.local/state}/tv/`. That list always starts with a bare `#EXTM3U`: mpv doesn't read a playlist as M3U when that line carries attributes (`x-tvg-url="…"`, `tvg-shift=…`), which many providers' playlists do.

## What's on (programme guide)

Name an XMLTV guide in your playlist's first line, the way most IPTV playlists already do:

```m3u
#EXTM3U url-tvg="https://example.com/guide.xml.gz"
```

`x-tvg-url` works too, and so do several guides separated by commas, local files, and `$TV_EPG` or `tv-check --epg-url` for a playlist without one. Channels are matched by `tvg-id`, and by name when they have none. TV then shows what's on in the channel banner (with a progress bar and what's next), the channel menus, the bar widget, and mpv's title, which the bar's media widget and `playerctl` show too. Search in the bar widget finds programmes as well as channels.

`tv-check --epg` fetches the guide in the background when TV starts and every 30 minutes after that, but only goes to the network when its cache (`~/.cache/tv/epg/`) is over 6 hours old (`--epg-max-age`). It keeps only your channels' programmes from an hour ago to 30 hours ahead, and refuses guides over 512 MiB uncompressed. Turn it off with `epg=no` in `~/.config/mpv/script-opts/tv.conf`.

## Two Channels at Once (PiP & Instant Swap)

`tv --pip <channel>` opens a muted, floating corner TV (`mpv-tv-pip`) alongside the main TV:
- `w` (or `Shift+ENTER` / `Shift`+click on a menu row) opens or switches the corner TV.
- `a` toggles audio between the main TV and corner TV.
- `x` (`tv --swap`) swaps the two Hyprland windows and player roles **instantly** without reopening either stream. Without Hyprland's `hyprctl eval`, the two TVs swap channels instead.

## Quickshell Bar Widget (`eyad.tv`)

While TV runs, the Omarchy bar widget shows the live channel: click to see what's on and search every channel and programme, browse favorites/recent, or open a channel in PiP; scroll changes channel; middle-click jumps back; right-click opens `uosc`'s channel menu. In the popup, `↑`/`↓` choose a channel, `Enter` watches it, and `Shift+Enter` (or a middle-click on the row) opens it in the corner TV. It follows Omarchy's language setting (English and Arabic so far; add `i18n/<code>.json` for more), and `omarchy-shell eyad.tv toggle` opens it from anywhere.

## Media keys and the media widget

With [`mpv-mpris`](https://github.com/hoyon/mpv-mpris) installed (Arch: `mpv-mpris`), TV is an MPRIS player: the media keys, `playerctl` and the bar's media widget control it, next/previous change channel, and its title is the channel and what's on. Arch's package loads it for every mpv; for a copy mpv doesn't load on its own, point `$TV_MPRIS` at its `mpris.so`.

## Hyprland rules and keys

`.config/hypr/tv.lua` keeps TV fully opaque, floats and pins the corner TV top-right without stealing focus, and binds two keys:

| Key | Does |
|---|---|
| `SUPER+ALT+O` | Channel search in the bar while TV runs (TV's own menu without the widget); starts TV otherwise |
| `SUPER+ALT+SHIFT+O` | Swap the corner TV and the main one |

Omarchy 4.6 configures Hyprland in Lua, so load it from `~/.config/hypr/hyprland.lua`, after Omarchy's defaults:

```lua
-- tv_bindings = false   -- the rules, without the keys
require("default.hypr.require_optional").module("hypr.tv")
```

## Requirements

- `mpv` and `uosc` (Arch: `mpv` + `mpv-uosc`; without `uosc`, falls back to mpv's built-in playlist picker)
- `ffmpeg` (`ffprobe`), `curl` and [`uv`](https://docs.astral.sh/uv/) (runs `tv-check`, the playlist parser and channel checker)
- Optional: Hyprland (for instant window `--swap`), Omarchy 4.6+ (the `eyad.tv` bar widget, the Lua window rules and keys, notifications), and `mpv-mpris` (media keys). Everything else works in any Wayland or X11 desktop.

## Install

### Arch Linux package

Build a pacman package from the latest release and install it:

```sh
git clone https://github.com/eyadsibai/omarchy-tv.git
cd omarchy-tv/packaging/arch && makepkg -si
mkdir -p ~/.config/tv && cp -n /usr/share/omarchy-tv/examples/tv.m3u ~/.config/tv/   # or your own playlist
tv
```

Optional: `systemctl --user enable --now tv-check.timer` for weekly dead-channel pruning (with a notification when channels are pruned or revived). On Omarchy:

```sh
ln -s /usr/share/omarchy-tv/omarchy-plugin/eyad.tv ~/.config/omarchy/plugins/ && omarchy bar put eyad.tv
ln -s /usr/share/omarchy-tv/hypr/tv.lua ~/.config/hypr/tv.lua   # then load it from hyprland.lua (above)
```

To change the mpv profile or script, copy `/usr/share/omarchy-tv/mpv` to `~/.config/mpv/tv`; `tv` uses your copy when there is one.

### From the git checkout

```sh
git clone https://github.com/eyadsibai/omarchy-tv.git ~/dev/omarchy-tv
~/dev/omarchy-tv/install.sh
# Optional weekly dead-channel pruning & revival timer:
systemctl --user enable --now tv-check.timer
```

`install.sh` symlinks the tools, mpv profile and script, systemd user units, desktop entry, Omarchy plugin and Hyprland drop-in into `$HOME`, puts the widget on the bar, and tells you the line to add to `hyprland.lua` if it isn't there yet. If you don't have a playlist yet, it copies `examples/tv.m3u` to `~/.config/tv/tv.m3u`. If a file it would link is already there, it's moved aside to `<name>.bak-<timestamp>`, never overwritten. Run it again after `git pull`: it also removes links that an older version left behind. GNU Stow (`stow -t ~ .`) works too.

To remove it: `~/dev/omarchy-tv/install.sh --uninstall`. This removes the links and the timer, and keeps your playlist and state.

### Nix and Home Manager

The flake builds the same package (`nix build github:eyadsibai/omarchy-tv`), and has a Home Manager module. mpv, ffmpeg and curl still come from your system:

```nix
imports = [ inputs.omarchy-tv.homeManagerModules.default ];
programs.omarchy-tv = {
  enable = true;
  playlist = ./tv.m3u;   # optional: linked to ~/.config/tv/tv.m3u
  checkTimer = true;     # optional: the weekly check
};
```

It links the bar widget and `~/.config/hypr/tv.lua`; put the widget on the bar once with `omarchy bar put eyad.tv`, and load the drop-in from `hyprland.lua`.

## How it fits together

| Part | Role |
|---|---|
| `.local/bin/tv` | Launcher: picks the channel, starts mpv, controls a running TV (`--ctl`, `--swap`, `--bar`) |
| `.local/bin/tv-check` | The playlist parser (`--dump [--json]`) and channel checker (`--prune`, `--revive`) |
| `.config/mpv/tv/tv.conf` | The `[tv]` mpv profile |
| `.config/mpv/tv/tv/` | The mpv script: `main.lua` plus modules for channels, menus, banner, playback and keys. Script options are documented in `options.lua` |
| `.config/omarchy/plugins/eyad.tv/` | The bar widget (`BarWidget.qml`) and its strings (`i18n/`) |
| `.config/hypr/tv.lua` | Hyprland window rules and keys, for `hyprland.lua` to load |
| `packaging/arch/` | The Arch package (`PKGBUILD`), built from the tagged GitHub release |
| `flake.nix`, `packaging/nix/` | The Nix package and Home Manager module |

## Security note

Guides are parsed with Python's XML parser, which doesn't fetch external entities and (with expat 2.4 or newer, as on Arch) refuses entity bombs, and everything a playlist or guide names (channels, programmes) is shown as plain text in the bar widget and escaped in mpv's banner.

`tv-check` probes streams with TLS certificate checks off (`ffprobe -tls_verify 0`), because mpv doesn't verify them either when it plays. Otherwise the checker would mark channels with broken or self-signed certificates as dead even though they play fine. Probes only read stream headers, and nothing is sent to a stream except the headers in your playlist.

## Tests

```sh
tests/parsers.sh
uv run --no-project --python '>=3.12' python -B -m unittest discover -s tests -v
```

CI also runs `shellcheck`, `ruff`, `luacheck` and a QML syntax check (`qmlformat`), and tries an install and uninstall in a scratch home. See [CHANGELOG.md](CHANGELOG.md) for releases.

## License

MIT
