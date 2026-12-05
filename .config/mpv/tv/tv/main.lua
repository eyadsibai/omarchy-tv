-- tv — "TV mode" for mpv. Loaded only by the [tv] profile in tv.conf
-- (script=~~/tv/tv), so none of this touches normal video playback.
--
-- What it adds on top of a plain playlist:
--   * Per-channel HTTP headers. mpv ignores the #EXTVLCOPT:http-referrer /
--     http-user-agent lines (and the http-referrer="…" EXTINF attributes) that
--     iptv-org playlists rely on; without them many channels never load. tv-check,
--     the one playlist parser, reads them and they're applied per file on load.
--   * Signed URLs (tv-resolve="…" EXTINF attribute): a fresh tokenized link is
--     fetched each time the channel opens or reconnects.
--   * Channel menus (uosc): ENTER or c files channels under tidy categories
--     (News, Movies, Kids & Family…) with Favorites and Recent on top; / lists
--     them all with the search open. Names drop "(1080p)"; "[Geo-blocked]" and
--     "[Not 24/7]" become tags. Falls back to mpv's built-in select.lua.
--   * Favorites (s, or Ctrl+S on a menu row) and the last channel (TAB).
--   * A channel banner (logo, number, name, category, language), and uosc's
--     colours, from the Omarchy theme; both follow a theme change while playing.
--   * $XDG_RUNTIME_DIR/tv/now.json for the Omarchy bar (`tv --bar`), and script
--     messages tv-menu / tv-next / tv-prev / tv-last / tv-star / tv-play / tv-mute /
--     tv-unmute / tv-quit for `tv --ctl`.
--   * A second, corner TV (`tv --pip`, pip=yes): it leaves the main TV's last
--     channel, recent list and bar files alone and writes pip.json instead. In
--     either, a moves the sound to the other TV (or back) and x swaps the two TVs:
--     their windows trade places and roles (`tv --swap`), no stream reopens. In the
--     main TV, w opens the channel playing in the corner TV (or switches the open
--     one), and Shift+ENTER or Shift+click on a menu row opens that channel there.
--   * Remote-style channel numbers: type digits (0-9 / keypad), ENTER or a
--     short pause jumps to that channel.  r reloads the current channel.
--     PGUP/PGDN change channel, / or Shift+ENTER searches all channels,
--     -/+ change the volume and M mutes.
--   * Auto-reconnect when a live stream drops (EOF on a stream that should
--     never end), a few times per channel before stopping (r tries again).
--   * Dead-channel guard: a failing channel is skipped with an OSD note (after
--     one retry if tv-check last saw it alive), but a long run of failures
--     (network down) stops zapping instead of looping through the whole list.
--   * What's on, from the playlist's programme guide (#EXTM3U url-tvg="…"): in the
--     banner, the menus, the bar and mpv's title (which MPRIS players such as the
--     bar's media widget show). tv-check --epg fetches and caches it.
--   * Remembers the last channel in ~/.local/state/tv/last so the `tv`
--     launcher can resume there.
--
-- Modules: options (script options, documented there), util, channels (playlist
-- metadata, health, names and categories), state (current channel, favorites,
-- recent), epg (programme guide), banner (theme and channel banner), status
-- (bar files), menu, playback (headers, reconnect, dead channels) and keys.

local mp = require 'mp'
local o = require 'options'
local util = require 'util'
local channels = require 'channels'
local state = require 'state'
local banner = require 'banner'
local epg = require 'epg'
local status = require 'status'
require 'playback'
require 'keys'

-- The playlist metadata is read on the first channel's on_load hook (which mpv
-- waits for), not here: running tv-check while the script loads would hold up
-- its key bindings and events, and older mpv (0.37) starts playing without
-- waiting for scripts to finish loading.
channels.refresh_health()
state.load_lists()
banner.load_theme()
mp.add_periodic_timer(3, function()
    if banner.load_theme() then banner.refresh() end
end)

-- The guide: fetched in the background once the playlist is known (tv-check
-- only goes to the network when its cache is stale), then everything that
-- shows what's on follows it, and the programme changing on the hour.
local function on_guide()
    status.update_title()
    status.write_now()
    status.write_channels()
    banner.refresh()
end
epg.on_change(on_guide)
mp.register_event('file-loaded', function() epg.refresh(channels.meta.path) end)
if o.epg then
    mp.add_periodic_timer(o.epg_refresh, function() epg.refresh(channels.meta.path) end)
    local showing = nil
    mp.add_periodic_timer(20, function()
        if not epg.loaded() then return end
        local on_now = epg.at(state.current.url)
        local key = on_now and (on_now.start .. on_now.title) or ''
        if key ~= showing then
            showing = key
            on_guide()
        else
            banner.refresh()   -- the progress bar
        end
    end)
end

-- Test hook (tests/parsers.sh): the metadata as read through tv-check, then quit.
if o.dump ~= '' then
    channels.refresh_meta()
    local f = assert(io.open(util.expand(o.dump), 'w'))
    for url, e in pairs(channels.meta.by_url) do
        f:write(e.group, '\t', e.title, '\t', url, '\n')
    end
    f:close()
    mp.command('quit')
end
