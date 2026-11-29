-- What is known about each channel: playlist metadata (from tv-check, the one M3U
-- parser), tv-check's health record, and the tidy name / category / language the
-- menus, banner and bar show.

local mp = require 'mp'
local msg = require 'mp.msg'
local utils = require 'mp.utils'
local o = require 'options'
local util = require 'util'

local M = {}

-- ---------------------------------------------------------------------------
-- Playlist metadata (group, headers, logo) keyed by URL
-- ---------------------------------------------------------------------------

M.meta = { by_url = {}, groups = {}, path = nil, mtime = nil }

local function playlist_path()
    local p = o.playlist ~= '' and o.playlist or mp.get_property('options/playlist')
    if not p or p == '' then
        p = mp.get_property('playlist/0/playlist-path')
    end
    return util.expand(p)
end

-- `tv-check --dump --json`: the channels in playlist order. mpv's own M3U reader
-- splits EXTINF at the first comma and ignores the #EXTVLCOPT header lines, so
-- tv-check's reading is what names channels and sets their headers.
local function parse_playlist(path)
    local r = mp.command_native({
        name = 'subprocess', playback_only = false, capture_stdout = true, capture_stderr = true,
        args = { o.check, '--dump', '--json', '-p', path },
    })
    if not r or r.status ~= 0 then
        msg.warn('tv-check could not read ' .. path .. ': ' .. util.trim((r and r.stderr) or 'failed to run'))
        return nil
    end
    local list = utils.parse_json(r.stdout)
    if type(list) ~= 'table' then return nil end
    local by_url, groups, seen = {}, {}, {}
    for _, c in ipairs(list) do
        -- the first entry for a URL wins, as in mpv's numbering of the menu
        if type(c) == 'table' and c.url and not by_url[c.url] then
            by_url[c.url] = {
                url = c.url, title = c.name, group = c.group, referrer = c.referrer,
                user_agent = c.user_agent, origin = c.origin, resolve = c.resolve, logo = c.logo,
            }
            if not seen[c.group] then
                seen[c.group] = true
                groups[#groups + 1] = c.group
            end
        end
    end
    return { by_url = by_url, groups = groups }
end

function M.refresh_meta()
    local meta = M.meta
    local path = playlist_path()
    if not path then return end
    local info = utils.file_info(path)
    local mtime = info and info.mtime or nil
    if meta.path == path and meta.mtime == mtime and next(meta.by_url) then return end
    local parsed = parse_playlist(path)
    if not parsed then
        msg.warn('could not read playlist metadata from ' .. path)
        return
    end
    meta.by_url, meta.groups, meta.path, meta.mtime = parsed.by_url, parsed.groups, path, mtime
    local n = 0
    for _ in pairs(meta.by_url) do n = n + 1 end
    msg.info(string.format('loaded metadata for %d channels in %d groups from %s', n, #meta.groups, path))
end

function M.entry_for(url)
    if not url then return nil end
    return M.meta.by_url[url]
end

-- ---------------------------------------------------------------------------
-- Per-URL failure streaks from tv-check (optional)
-- ---------------------------------------------------------------------------

local health = { by_url = {}, mtime = nil }

function M.refresh_health()
    local path = util.expand(o.health_file)
    if not path then return end
    local info = utils.file_info(path)
    if not info then return end
    if health.mtime == info.mtime then return end
    local f = io.open(path, 'r')
    if not f then return end
    local data = utils.parse_json(f:read('*a'))
    f:close()
    if type(data) == 'table' then
        health.by_url, health.mtime = data, info.mtime
    end
end

-- true = last probe fine, false = last probe failed, nil = unknown
function M.known_state(url)
    local rec = url and health.by_url[url]
    if type(rec) ~= 'table' or rec.fails == nil then return nil end
    return tonumber(rec.fails) == 0
end

-- ---------------------------------------------------------------------------
-- Tidy names and categories. Group-titles that read "<source> - <kind>"
-- (Shahid - Drama, IPTV - News, English - Movies) are filed under the kind,
-- folded into a few categories, and the source becomes a language (the
-- languages / default_language options). The m3u keeps its own groups; tv and
-- tv-check still use those.
-- ---------------------------------------------------------------------------

M.CATEGORIES = {   -- menu order; the first whose words match the kind wins
    { 'News', { 'news', 'business' } },
    { 'General', { 'general', 'entertainment', 'shows', 'comedy', 'cooking', 'food' } },
    { 'Series & Drama', { 'series', 'drama' } },
    { 'Movies', { 'movie', 'classic', 'cinema' } },
    { 'Kids & Family', { 'kids', 'animation', 'family' } },
    { 'Sports', { 'sport', 'outdoor' } },
    { 'Documentary', { 'documentary', 'culture', 'education' } },
    { 'Music & Radio', { 'music', 'radio' } },
    { 'Religious', { 'religious' } },
}
M.OTHER = 'Other'

function M.category_of(group)
    local kind = (group:match('^.- %- (.+)$') or group):lower()
    for _, c in ipairs(M.CATEGORIES) do
        for _, word in ipairs(c[2]) do
            if kind:find(word, 1, true) then return c[1] end
        end
    end
    return M.OTHER
end

function M.language_of(group)
    local source = group:match('^(.-) %- .+$')
    if not source then return nil end
    return o.language_of_source[source:lower()] or o.default_language
end

-- "Rotana Cinema KSA (1080p) [Geo-blocked]" -> "Rotana Cinema KSA", { "geo-blocked" }
function M.tidy_title(title)
    local tags = {}
    for tag in title:gmatch('%[([^%]]+)%]') do tags[#tags + 1] = tag:lower() end
    local name = title:gsub('%s*%[[^%]]*%]', ''):gsub('%s*%(%d+[pi]%)', '')
    name = util.trim(name)
    return name ~= '' and name or title, tags
end

-- Everything the menu, banner and bar show about a channel.
function M.info(url, fallback_title)
    local e = M.entry_for(url)
    local title = (e and e.title and e.title ~= '') and e.title or fallback_title or url or '?'
    local name, tags = M.tidy_title(title)
    local group = e and e.group or M.OTHER
    return {
        url = url, name = name, tags = tags, logo = e and e.logo,
        category = M.category_of(group), language = M.language_of(group),
    }
end

-- ---------------------------------------------------------------------------
-- Signed URLs: tv-resolve="<m3u url>" fetches that playlist on every load and
-- plays its line whose URL (minus the ?query) matches the channel's, so short-
-- lived tokens are fresh on each zap and reconnect. The playlist keeps the bare
-- URL, so numbering, health and last-channel stay keyed on it.
-- ---------------------------------------------------------------------------

function M.resolve_url(e)
    local r = mp.command_native({
        name = 'subprocess', playback_only = false, capture_stdout = true, capture_stderr = true,
        args = { 'curl', '-fsSL', '--max-time', '10', '-A', 'Mozilla/5.0', e.resolve },
    })
    if not r or r.status ~= 0 then
        msg.warn('could not fetch ' .. e.resolve .. ': ' .. util.trim((r and r.stderr) or 'curl failed'))
        return nil
    end
    local base = e.url:match('^[^?]*')
    for line in r.stdout:gmatch('[^\r\n]+') do
        line = util.trim(line)
        if not line:match('^#') and line:match('^[^?]*') == base then return line end
    end
    msg.warn(e.resolve .. ' has no link for ' .. base)
    return nil
end

return M
