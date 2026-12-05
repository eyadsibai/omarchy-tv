-- Channel menus (uosc, grouped, searchable) with select.lua fallback, favorites,
-- and opening a channel here or in the corner TV.

local mp = require 'mp'
local utils = require 'mp.utils'
local o = require 'options'
local util = require 'util'
local channels = require 'channels'
local state = require 'state'
local banner = require 'banner'
local status = require 'status'
local epg = require 'epg'

local M = {}

-- mpv's flat playlist picker, for when uosc isn't running. uosc can come from the
-- mpv config or from the tv launcher, so callers just try it first: a message to
-- a script that isn't loaded fails quietly.
local function select_playlist()
    mp.commandv('script-binding', 'select/select-playlist')
end

-- Every playlist entry with what the menus show: tidy name, category, tags,
-- number, favorite and dead marks. Both menus are built from this.
local function channel_list()
    channels.refresh_meta()
    channels.refresh_health()
    local playlist = mp.get_property_native('playlist') or {}
    local list = {}
    local t = os.time()
    for i, item in ipairs(playlist) do
        local c = channels.info(item.filename, item.title ~= '' and item.title or nil)
        c.number = i
        c.active = item.current or false
        c.dead = channels.known_state(item.filename) == false
        c.favorite = state.favorites[item.filename] == true
        local on_now = epg.at(item.filename, t)
        c.programme = on_now and on_now.title or nil
        list[#list + 1] = c
    end
    return list
end

local function menu_item(c, with_category)
    local hint = {}
    if c.programme then hint[#hint + 1] = '▶ ' .. util.utf8_cut(c.programme, 28) end
    if with_category then hint[#hint + 1] = c.category end
    for _, tag in ipairs(c.tags) do hint[#hint + 1] = tag end
    if c.dead then hint[#hint + 1] = '✗' end
    hint[#hint + 1] = tostring(c.number)
    return {
        title = (c.favorite and '★ ' or '') .. c.name,
        hint = table.concat(hint, '  ·  '),
        value = c.url,
        active = c.active,
        muted = c.dead,
    }
end

-- Menus answer through menu-event (below), so starring a row (Ctrl+S) can
-- update the menu in place instead of closing it.
local MENU_CALLBACK = { mp.get_script_name(), 'menu-event' }
local FOOTNOTE = 'type to search · Ctrl+S stars · Shift+ENTER in the corner · TAB last channel'

local function grouped_menu()
    local list = channel_list()
    if #list == 0 then return nil end
    local by_url, by_category, favs = {}, {}, {}
    for _, c in ipairs(list) do
        by_url[c.url] = c
        by_category[c.category] = by_category[c.category] or {}
        table.insert(by_category[c.category], menu_item(c))
        if c.favorite then favs[#favs + 1] = menu_item(c, true) end
    end
    local items, selected = {}, 1
    local function group(title, entries, active)
        items[#items + 1] = { title = title, hint = tostring(#entries), items = entries, active = active }
        return #items
    end
    if #favs > 0 then group('★ Favorites', favs) end
    local recents = {}
    for _, url in ipairs(state.recent) do
        if by_url[url] then recents[#recents + 1] = menu_item(by_url[url], true) end
    end
    if #recents > 0 then group('↺ Recent', recents) end
    if #items > 0 then items[#items].separator = true end
    local playing = state.current.url and by_url[state.current.url]
    local order = {}
    for _, cat in ipairs(channels.CATEGORIES) do order[#order + 1] = cat[1] end
    order[#order + 1] = channels.OTHER
    for _, name in ipairs(order) do
        if by_category[name] then
            local i = group(name, by_category[name], playing and playing.category == name or false)
            if playing and playing.category == name then selected = i end
        end
    end
    return {
        type = 'tv-channels', title = 'Channels', items = items, selected_index = selected,
        search_submenus = true, callback = MENU_CALLBACK, bind_keys = { 'ctrl+s' },
        footnote = FOOTNOTE .. ' · / all channels',
    }
end

local function flat_menu()
    local list = channel_list()
    if #list == 0 then return nil end
    local items, selected = {}, 1
    for i, c in ipairs(list) do
        items[i] = menu_item(c, true)
        if c.active then selected = i end
    end
    return {
        type = 'tv-all-channels', title = 'All channels', items = items, selected_index = selected,
        search_style = 'palette', callback = MENU_CALLBACK, bind_keys = { 'ctrl+s' },
        footnote = FOOTNOTE .. ' · c by category',
    }
end

local menu_builders = { ['tv-channels'] = grouped_menu, ['tv-all-channels'] = flat_menu }

local function open_menu(menu)
    if not menu then
        util.osd('Playlist is empty')
        return
    end
    -- (…) keeps one value: older mpv (0.37) also returns a nil error, which commandv rejects.
    if not mp.commandv('script-message-to', 'uosc', 'open-menu', (utils.format_json(menu))) then
        select_playlist()
    end
end

-- ENTER / c: Favorites, Recent, then the categories, on the current channel's.
function M.open_channel_menu() open_menu(grouped_menu()) end
-- / and Shift+ENTER: every channel in one list, search box open.
function M.open_all_channels() open_menu(flat_menu()) end

-- A URL's channel number (1-based playlist position), or nil.
function M.number_of(url)
    for i, item in ipairs(mp.get_property_native('playlist') or {}) do
        if item.filename == url then return i end
    end
    return nil
end

function M.play_url(url)
    local n = M.number_of(url)
    if n then mp.commandv('playlist-play-index', tostring(n - 1)) end
    return n ~= nil
end

-- Channel n in the corner TV: `tv --pip <n>` opens it, or switches the open one.
-- `run` detaches, so the corner TV outlives this one. In the corner TV itself
-- there's no other corner: the channel just plays here.
function M.play_in_corner(n)
    if not n then return end
    if o.pip then
        mp.commandv('playlist-play-index', tostring(n - 1))
        return
    end
    mp.commandv('run', o.launcher, '--pip', tostring(n))
    local item = (mp.get_property_native('playlist') or {})[n] or {}
    util.osd('◳  ' .. channels.info(item.filename or '', item.title ~= '' and item.title or nil).name
        .. ' in the corner', 2)
end

function M.toggle_favorite(url)
    if not url then return end
    state.favorites[url] = not state.favorites[url] or nil
    state.save_favorites()
    if url == state.current.url then
        status.write_now()
        banner.refresh()
    end
    status.write_channels()
    return state.favorites[url] == true
end

mp.register_script_message('menu-event', function(json)
    local ev = utils.parse_json(json)
    if type(ev) ~= 'table' then return end
    local menu_type = ev.menu_id and ev.menu_id:match('^tv%-all') and 'tv-all-channels' or nil
    if ev.type == 'activate' and type(ev.value) == 'string' then
        for name in pairs(menu_builders) do mp.commandv('script-message-to', 'uosc', 'close-menu', name) end
        if ev.shift then M.play_in_corner(M.number_of(ev.value)) else M.play_url(ev.value) end
    elseif ev.type == 'key' and ev.key == 'ctrl+s' and type(ev.selected_item) == 'table'
        and type(ev.selected_item.value) == 'string' then
        M.toggle_favorite(ev.selected_item.value)
        for name, build in pairs(menu_builders) do
            if not menu_type or menu_type == name then
                local m = build()
                if m then mp.commandv('script-message-to', 'uosc', 'update-menu', (utils.format_json(m))) end
            end
        end
    end
end)

return M
