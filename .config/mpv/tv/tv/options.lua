-- Script options (script-opts/tv.conf or --script-opts=tv-<key>=<value>):
--   playlist=<path>            m3u to read metadata from (default: --playlist)
--   check=<path>               tv-check, which parses the playlist (default: the one
--                              installed next to this script, else tv-check on $PATH)
--   max_failures=8             consecutive load failures before zapping stops
--   reload_on_eof=yes          reconnect when a live stream ends
--   reload_max=3               reconnect attempts per channel per reload_window
--   reload_window=120          seconds
--   digit_timeout=1.5          seconds before a typed channel number is applied
--   osd_seconds=2.5            how long messages stay up
--   banner_seconds=4           how long the channel banner stays up
--   languages=english:English,extra:World
--                              group-title "<source> - <kind>": the language shown for
--                              each source (case-insensitive)
--   default_language=          the language for any other source (empty: none shown)
--   theme_file=~/.local/state/omarchy/current/theme/colors.toml   Omarchy's colours;
--                              without it, uosc keeps its own and the banner a neutral set
--   favorites_file, recent_file   ~/.local/state/tv/{favorites,recent}
--   runtime_dir=$XDG_RUNTIME_DIR/tv   now.json for the bar
--   logo_dir=~/.cache/tv/logos       channel logos (tvg-logo), converted for mpv
--   state_file=~/.local/state/tv/last
--   epg=yes                    show what's on from the playlist's programme guide
--                              (#EXTM3U url-tvg="…"; tv-check --epg fetches and caches it)
--   epg_refresh=1800           seconds between asking tv-check whether the guide is stale
--   health_file=~/.local/state/tv/health.json   written by tv-check; channels it
--                              knows as good get one retry before being skipped,
--                              known-dead ones are skipped at once and muted in the menu
-- State defaults use $XDG_STATE_HOME/tv when XDG_STATE_HOME is nonempty.

local mp = require 'mp'
local utils = require 'mp.utils'

local state_home = os.getenv('XDG_STATE_HOME')
if not state_home or state_home == '' then state_home = '~/.local/state' end
local runtime_home = os.getenv('XDG_RUNTIME_DIR')
local default_runtime_dir = (runtime_home and runtime_home ~= '')
    and (runtime_home .. '/tv')
    or ('/tmp/tv-' .. (os.getenv('USER') or 'user'))

-- This script lives in <prefix>/.config/mpv/tv/tv/ and tv-check in <prefix>/.local/bin/,
-- both in the repo and once installed.
local function default_check()
    local dir = mp.get_script_directory()
    local prefix = dir and dir:match('^(.*)/[^/]+/[^/]+/[^/]+/[^/]+$')
    local beside = prefix and (prefix .. '/.local/bin/tv-check')
    if beside and utils.file_info(beside) then return beside end
    return 'tv-check'
end

local o = {
    playlist = '',
    check = '',
    max_failures = 8,
    reload_on_eof = true,
    reload_max = 3,
    reload_window = 120,
    digit_timeout = 1.5,
    osd_seconds = 2.5,
    banner_seconds = 4,
    languages = 'english:English,extra:World',
    default_language = '',
    theme_file = '~/.local/state/omarchy/current/theme/colors.toml',
    favorites_file = state_home .. '/tv/favorites',
    recent_file = state_home .. '/tv/recent',
    runtime_dir = default_runtime_dir,
    logo_dir = '~/.cache/tv/logos',
    pip = false,       -- the corner TV (tv --pip)
    launcher = 'tv',   -- the tv launcher, for messages to the other TV
    dump = '',   -- test hook (tests/parsers.sh): write parsed channels here and quit
    state_file = state_home .. '/tv/last',
    epg = true,
    epg_refresh = 1800,
    health_file = state_home .. '/tv/health.json',
}
require('mp.options').read_options(o, 'tv')
if o.check == '' then o.check = default_check() end

-- "english:English,extra:World" -> { english = 'English', extra = 'World' }
o.language_of_source = {}
for source, language in o.languages:gmatch('([^:,]+):([^,]+)') do
    o.language_of_source[source:lower()] = language
end
if o.default_language == '' then o.default_language = nil end

return o
