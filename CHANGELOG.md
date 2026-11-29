# Changelog

All notable changes to omarchy-tv. Versions follow [Semantic Versioning](https://semver.org);
the version lives in `.config/omarchy/plugins/eyad.tv/manifest.json`, and each release is
tagged `vX.Y.Z`.

## [Unreleased]

### Changed
- The Arch package isn't published to the AUR: build it from `packaging/arch/`
  with `makepkg -si` (it downloads the tagged release from GitHub). The AUR
  release script is gone.

## [0.2.0] — 2026-11-29

### Changed
- `tv-check` is now the only M3U parser. The `tv` launcher reads channels from
  `tv-check --dump`, and the mpv script from the new `tv-check --dump --json` (which
  includes headers, `tv-resolve` and `tvg-logo`). This replaces the separate awk and Lua parsers.
- The mpv script is split into modules under `.config/mpv/tv/tv/` (`main.lua`,
  `options`, `channels`, `state`, `banner`, `status`, `menu`, `playback`, `keys`),
  replacing the single `tv.lua`. Re-run `install.sh` to update the links.
- Channel languages come from the `languages` / `default_language` script options.
  Unknown sources no longer default to Arabic: set `default_language=Arabic` in
  `~/.config/mpv/script-opts/tv.conf` to keep the old behaviour.
- `install.sh` moves existing files aside (`<name>.bak-<timestamp>`) instead of
  overwriting them, removes stale links from older layouts, and gains `--uninstall`
  and `--no-restart`.

### Added
- An Arch Linux package on the AUR (`omarchy-tv`): it installs to `/usr`
  (`/usr/share/omarchy-tv/mpv` for the profile and script) and runs `tv-check` on
  the system Python. `tv` finds its profile in `~/.config/mpv/tv`, then the
  package's, then a git checkout's, and a missing playlist error now says how to
  copy the sample. `packaging/aur/release.sh` publishes a tagged version.
- CI lints the mpv script (`luacheck`) and the bar widget's QML syntax (`qmlformat`), checks the
  plugin manifest, and tests install/uninstall in a scratch home.
- README: using your own playlist, the supported M3U attributes, uninstalling, and
  why `tv-check` probes with TLS verification off.

## [0.1.0] — 2026-11-29

- First release: `tv` launcher, `tv-check` prune/revive with health streaks, mpv
  script with grouped uosc menus, banner, favorites, recent, reconnects, PiP and
  instant Hyprland swap, and the `eyad.tv` Omarchy bar widget.

[Unreleased]: https://github.com/eyadsibai/omarchy-tv/compare/v0.2.0...HEAD
[0.2.0]: https://github.com/eyadsibai/omarchy-tv/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/eyadsibai/omarchy-tv/releases/tag/v0.1.0
