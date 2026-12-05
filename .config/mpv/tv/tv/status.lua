-- The Omarchy bar's view of TV, in the runtime dir: now.json (pip.json for the
-- corner TV) on every change, channels.json for the bar's search. Both are
-- removed when mpv quits.

local mp = require 'mp'
local utils = require 'mp.utils'
local o = require 'options'
local util = require 'util'
local channels = require 'channels'
local state = require 'state'
local epg = require 'epg'

local M = {}

local function programme_json(p)
    return p and { title = p.title, start = p.start, stop = p.stop } or nil
end

function M.now_file() return util.expand(o.runtime_dir) .. (o.pip and '/pip.json' or '/now.json') end
function M.other_now_file() return util.expand(o.runtime_dir) .. (o.pip and '/now.json' or '/pip.json') end

function M.write_now()
    local url = state.current.url
    local pos = mp.get_property_number('playlist-pos') or -1
    if not url or pos < 0 then return end
    local c = channels.info(url, state.current.title)
    local favorite = state.favorites[url] == true
    local where = c.category .. (c.language and (' · ' .. c.language) or '')
    local on_now, on_next = epg.at(url)
    if on_now then where = where .. '\n' .. epg.span(on_now) .. '  ' .. on_now.title end
    util.write_atomic(M.now_file(), utils.format_json({
        pid = mp.get_property_number('pid'), number = pos + 1, name = c.name,
        -- `tv --ctl` reaches whichever player holds this role through it
        socket = util.expand(mp.get_property('input-ipc-server') or '') or '',
        muted = mp.get_property_bool('mute'),
        category = c.category, language = c.language, favorite = favorite,
        programme = programme_json(on_now), next = programme_json(on_next),
        text = '󰔂 ' .. (pos + 1) .. ' ' .. util.utf8_cut(c.name, 16),
        tooltip = c.name .. (favorite and ' ★' or '') .. '\n' .. where
            .. '\nclick: channels · right-click: next · middle-click: last channel',
    }) .. '\n')
end

-- Every channel for the bar's search, with favorites and recent channels by
-- number and what's on each one now. Rewritten only when something changed.
local last_channels_json = nil
function M.write_channels()
    if o.pip then return end   -- the main TV's job
    local playlist = mp.get_property_native('playlist') or {}
    local list, number_of = {}, {}
    local t = os.time()
    for i, item in ipairs(playlist) do
        local c = channels.info(item.filename, item.title ~= '' and item.title or nil)
        local on_now = epg.at(item.filename, t)
        number_of[item.filename] = i
        list[i] = { n = i, name = c.name, category = c.category, language = c.language or '',
            tags = table.concat(c.tags, ' · '), favorite = state.favorites[item.filename] == true,
            programme = on_now and on_now.title or '' }
    end
    local favs, recents = {}, {}
    for _, c in ipairs(list) do
        if c.favorite then favs[#favs + 1] = c.n end
    end
    for _, url in ipairs(state.recent) do
        if number_of[url] then recents[#recents + 1] = number_of[url] end
    end
    local json = utils.format_json({ channels = list, favorites = favs, recent = recents }) .. '\n'
    if json == last_channels_json then return end
    if util.write_atomic(util.expand(o.runtime_dir) .. '/channels.json', json) then last_channels_json = json end
end

-- The title mpv shows (window, MPRIS: the bar's media widget, playerctl): the
-- channel's tidy name and, from the guide, what's on.
function M.update_title()
    local url = state.current.url
    if not url then return end
    local c = channels.info(url, state.current.title)
    local on_now = epg.at(url)
    local title = c.name .. (on_now and (' · ' .. on_now.title) or '')
    if mp.get_property('file-local-options/force-media-title') ~= title then
        mp.set_property('file-local-options/force-media-title', title)
    end
end

-- Only our own: after a swap the other TV may have written this role's file.
local function owns(path)
    local f = io.open(path, 'r')
    if not f then return false end
    local data = utils.parse_json(f:read('*a') or '')
    f:close()
    return type(data) == 'table' and data.pid == mp.get_property_number('pid')
end

-- The bar shows which TV has the sound.
mp.observe_property('mute', 'bool', function() if state.current.url then M.write_now() end end)

mp.register_event('shutdown', function()
    if owns(M.now_file()) then os.remove(M.now_file()) end
    if not o.pip then os.remove(util.expand(o.runtime_dir) .. '/channels.json') end
    last_channels_json = nil
end)

return M
