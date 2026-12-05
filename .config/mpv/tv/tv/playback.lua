-- Opening channels: per-channel HTTP headers and signed links, the banner and
-- state on each zap, auto-reconnect when a live stream drops, and skipping dead
-- channels without looping through the whole list when the network is down.

local mp = require 'mp'
local msg = require 'mp.msg'
local o = require 'options'
local util = require 'util'
local channels = require 'channels'
local state = require 'state'
local banner = require 'banner'
local status = require 'status'

local M = {}

local current = state.current
local consecutive_failures = 0

-- ---------------------------------------------------------------------------
-- Per-channel HTTP headers (mpv ignores #EXTVLCOPT) and signed links
-- ---------------------------------------------------------------------------

mp.add_hook('on_load', 10, function()
    channels.refresh_meta()
    channels.refresh_health()
    local url = mp.get_property('stream-open-filename') or mp.get_property('path')
    local e = channels.entry_for(url)
    if not e then return end
    if e.resolve and e.resolve ~= '' then
        local signed = channels.resolve_url(e)
        if signed then
            mp.set_property('stream-open-filename', signed)
            msg.verbose('resolved ' .. (e.title or url))
        end
    end
    if e.referrer and e.referrer ~= '' then
        mp.set_property('file-local-options/referrer', e.referrer)
    end
    if e.user_agent and e.user_agent ~= '' then
        mp.set_property('file-local-options/user-agent', e.user_agent)
    end
    if e.origin and e.origin ~= '' then
        mp.set_property_native('file-local-options/http-header-fields', { 'Origin: ' .. e.origin })
    end
    if e.referrer or e.user_agent or e.origin then
        msg.verbose('applied headers for ' .. (e.title or url))
    end
    -- mpv splits EXTINF at the first comma, so a comma inside an attribute value
    -- leaves it with a mangled title; prefer the properly parsed one.
    local pos = mp.get_property_number('playlist-pos') or -1
    local mpv_title = pos >= 0 and mp.get_property(string.format('playlist/%d/title', pos)) or nil
    if e.title and e.title ~= '' and mpv_title ~= e.title then
        mp.set_property('file-local-options/force-media-title', e.title)
    end
end)

-- ---------------------------------------------------------------------------
-- Banner, bar files and last-channel memory on each zap
-- ---------------------------------------------------------------------------

local function playlist_title(pos)
    local url = mp.get_property(string.format('playlist/%d/filename', pos))
    local e = channels.entry_for(url)
    if e and e.title and e.title ~= '' then return e.title end
    local t = mp.get_property(string.format('playlist/%d/title', pos))
    if t and t ~= '' then return t end
    return url or '?'
end

mp.register_event('start-file', function()
    channels.refresh_meta()   -- usually already read by on_load, which ran first
    local pos = mp.get_property_number('playlist-pos') or -1
    current.pos = pos
    current.title = pos >= 0 and playlist_title(pos) or nil
    current.url = mp.get_property('path')
    if pos >= 0 then banner.show() end   -- at once; streams can take seconds to open
end)

mp.register_event('file-loaded', function()
    consecutive_failures = 0
    banner.show()   -- again: the timer restarts once the picture is there
    status.update_title()
    status.write_now()
    status.write_channels()
end)

-- Remembered from a hook, which mpv waits for, rather than from file-loaded: a
-- late event handler can see the next channel or none, and if mpv is already
-- quitting it kills the first run's mkdir.
mp.add_hook('on_preloaded', 50, function()
    if o.pip then return end   -- the corner TV doesn't move the main one's last channel
    state.remember_channel(mp.get_property('path'))
    state.push_recent(mp.get_property('path'))
end)

-- ---------------------------------------------------------------------------
-- Auto-reconnect: a live stream that reaches EOF has dropped, not finished
-- ---------------------------------------------------------------------------

local reloads = {}   -- url -> { n = attempts, since = time }

-- mpv has already begun the next entry when end-file fires; playlist-play-index
-- cancels that and reopens the given channel.
local function replay(pos, reason)
    util.osd(reason)
    mp.commandv('playlist-play-index', tostring(pos))
end

local function reconnect_after_eof()
    local url, pos = current.url, current.pos
    if not o.reload_on_eof or not url or not pos or pos < 0 then return end
    local now = mp.get_time()
    local r = reloads[url]
    if not r or now - r.since > o.reload_window then
        r = { n = 0, since = now }
        reloads[url] = r
    end
    local title = current.title or url
    if r.n >= o.reload_max then
        msg.warn(title .. ' keeps dropping; stopping')
        mp.commandv('stop', 'keep-playlist')
        util.osd(string.format('✗  %s keeps dropping — r retries · ENTER picks a channel', title), 6)
        return
    end
    r.n = r.n + 1
    replay(pos, string.format('⟳  %s dropped — reconnecting (%d/%d)', title, r.n, o.reload_max))
end

-- r: also works after a stop, since current still holds the channel that gave up.
function M.reload()
    if not current.pos or current.pos < 0 then
        util.osd('No channel to reload — press ENTER to pick one', 3)
        return
    end
    if current.url then reloads[current.url] = nil end
    replay(current.pos, '⟳  Reloading ' .. (current.title or 'channel'))
end

-- ---------------------------------------------------------------------------
-- Failure handling: skip dead channels, but stop zapping if everything fails
-- ---------------------------------------------------------------------------

local retried = {}   -- url -> time of the last automatic retry

local function handle_load_error(ev)
    local title = current.title or '?'
    local url, pos = current.url, current.pos
    -- A channel tv-check saw alive most likely just hiccuped (CDNs drop the odd
    -- first segment): play it again once before treating it as dead.
    -- (on_load_fail can't do this: mpv only re-opens when the URL changes.)
    -- Known-dead channels are skipped straight away.
    if url and pos and pos >= 0 and channels.known_state(url) == true then
        local now = mp.get_time()
        if not retried[url] or now - retried[url] > 60 then
            retried[url] = now
            msg.info('load failed for ' .. title .. '; retrying once')
            replay(pos, string.format('⟳  %s failed to load — retrying', title))
            return
        end
    end
    consecutive_failures = consecutive_failures + 1
    if consecutive_failures >= o.max_failures then
        msg.warn(string.format('%d consecutive channel failures; stopping', consecutive_failures))
        -- stop keeps the window (idle=yes in the profile) and the playlist
        mp.commandv('stop', 'keep-playlist')
        util.osd(string.format('✗  %d channels in a row failed (dead links, or no connection).\n'
            .. 'PGDN keeps going · ENTER picks a channel · r retries', consecutive_failures), 8)
        consecutive_failures = 0
    else
        util.osd(string.format('✗  %s unavailable (%s) — skipping', title, ev.file_error or 'load error'), 3)
    end
end

mp.register_event('end-file', function(ev)
    if ev.reason == 'eof' then
        reconnect_after_eof()
    elseif ev.reason == 'error' then
        handle_load_error(ev)
    end
end)

return M
