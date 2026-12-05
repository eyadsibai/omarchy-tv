-- The programme guide. tv-check --epg fetches the playlist's XMLTV guide in the
-- background when its cache is stale and prints the cache's path; this module
-- reads that cache (programmes keyed by channel URL) and says what's on now and
-- next. Without a url-tvg in the playlist there's simply no guide.

local mp = require 'mp'
local msg = require 'mp.msg'
local utils = require 'mp.utils'
local o = require 'options'
local util = require 'util'

local M = {}

local guide = { path = nil, mtime = nil, by_url = {} }
local listeners = {}
local fetching = false

local function load()
    if not guide.path then return false end
    local info = utils.file_info(guide.path)
    if not info or info.mtime == guide.mtime then return false end
    local f = io.open(guide.path, 'r')
    if not f then return false end
    local data = utils.parse_json(f:read('*a') or '')
    f:close()
    if type(data) ~= 'table' or type(data.channels) ~= 'table' then
        msg.warn('could not read the programme guide ' .. guide.path)
        return false
    end
    guide.by_url, guide.mtime = data.channels, info.mtime
    return true
end

-- fn() runs whenever a (newer) guide has been loaded.
function M.on_change(fn) listeners[#listeners + 1] = fn end

-- Ask tv-check for the guide of playlist; it only fetches when the cache is stale.
function M.refresh(playlist)
    if not o.epg or fetching or not playlist then return end
    fetching = true
    mp.command_native_async({
        name = 'subprocess', playback_only = false, capture_stdout = true, capture_stderr = true,
        args = { o.check, '--epg', '-p', playlist },
    }, function(ok, r)
        fetching = false
        local path = (ok and r and r.status == 0) and util.trim(r.stdout or '') or ''
        if path == '' then
            local err = r and util.trim(r.stderr or '') or ''
            if err ~= '' then msg.verbose(err) end
            return
        end
        guide.path = path
        if load() then
            for _, fn in ipairs(listeners) do fn() end
        end
    end)
end

local function programme(p)
    if type(p) ~= 'table' or type(p[3]) ~= 'string' then return nil end
    return { start = tonumber(p[1]), stop = tonumber(p[2]), title = p[3], desc = p[4] or '' }
end

-- What's on url at time t (default now), and what's next; either can be nil.
function M.at(url, t)
    local list = url and guide.by_url[url]
    if type(list) ~= 'table' then return nil, nil end
    t = t or os.time()
    for i, p in ipairs(list) do
        local start, stop = tonumber(p[1]) or 0, tonumber(p[2]) or 0
        if start <= t and t < stop then return programme(p), programme(list[i + 1]) end
        if start > t then return nil, programme(p) end
    end
    return nil, nil
end

-- "18:00–19:30" in local time.
function M.span(p)
    if not p then return '' end
    return os.date('%H:%M', p.start) .. '–' .. os.date('%H:%M', p.stop)
end

-- 0..1 through p.
function M.progress(p, t)
    if not p or not p.stop or p.stop <= p.start then return 0 end
    return math.max(0, math.min(1, ((t or os.time()) - p.start) / (p.stop - p.start)))
end

function M.loaded() return next(guide.by_url) ~= nil end

return M
