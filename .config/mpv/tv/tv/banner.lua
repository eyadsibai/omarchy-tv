-- The Omarchy theme (uosc's colours and the banner's, re-read every few seconds
-- so a theme change shows while TV plays), and the channel banner: bottom-left,
-- logo (tvg-logo, else initials), number and name, category · language ·
-- position, LIVE, what's on with how far through it is and what's next (when the
-- playlist has a guide), and the channel TAB goes back to.

local mp = require 'mp'
local utils = require 'mp.utils'
local o = require 'options'
local util = require 'util'
local channels = require 'channels'
local state = require 'state'
local epg = require 'epg'

local M = {}

-- ---------------------------------------------------------------------------
-- Theme. Without the theme file uosc keeps its own colours.
-- ---------------------------------------------------------------------------

local theme = {
    background = '141414', surface = '242424', foreground = 'e6e6e6',
    muted = '9a9a9a', accent = '69c5ff', red = 'ff616e', green = 'a5e075', yellow = 'e5c07b',
}
local theme_text = nil

local function apply_uosc_colors()
    local t = theme
    mp.commandv('change-list', 'script-opts', 'append', 'uosc-color=' .. table.concat({
        'foreground=' .. t.accent, 'foreground_text=' .. t.background,
        'background=' .. t.background, 'background_text=' .. t.foreground,
        'curtain=' .. t.background, 'window_border=' .. t.accent,
        'success=' .. t.green, 'error=' .. t.red, 'match=' .. t.yellow,
    }, ','))
end

-- true when the theme changed
function M.load_theme()
    local path = util.expand(o.theme_file)
    local f = path and io.open(path, 'r')
    if not f then return false end
    local text = f:read('*a')
    f:close()
    if text == theme_text then return false end
    theme_text = text
    local v = {}
    for key, hex in text:gmatch('([%w_]+)%s*=%s*"#?(%x%x%x%x%x%x)"') do v[key] = hex:lower() end
    theme.background = v.background or theme.background
    theme.surface = v.lighter_background or v.selection or theme.surface
    theme.foreground = v.foreground or theme.foreground
    theme.muted = v.muted or v.dark_foreground or theme.muted
    theme.accent = v.accent or theme.accent
    theme.red = v.red or theme.red
    theme.green = v.green or theme.green
    theme.yellow = v.yellow or theme.yellow
    apply_uosc_colors()
    return true
end

-- ---------------------------------------------------------------------------
-- Banner
-- ---------------------------------------------------------------------------

local overlay = mp.create_osd_overlay('ass-events')
-- pending: asked to show before the window had a size (the first channel, at
-- start); it's drawn as soon as the window has one.
local shown, pending, timer = false, false, nil
local LOGO_ID, LOGO_PX = 61, 128
local logo_failed, logo_fetching = {}, {}

local function ass_color(hex) return '&H' .. hex:sub(5, 6) .. hex:sub(3, 4) .. hex:sub(1, 2) .. '&' end
local function ass_text(s) return (s:gsub('\\', '\\\\'):gsub('{', '\\{'):gsub('}', '\\}'):gsub('\n', ' ')) end

local function ass_rect(x, y, w, h, hex, alpha)
    return string.format('{\\an7\\pos(%d,%d)\\bord0\\shad0\\1c%s\\1a&H%s&\\p1}m 0 0 l %d 0 %d %d 0 %d{\\p0}',
        x, y, ass_color(hex), alpha or '00', w, w, h, h)
end

local function ass_line(x, y, align, size, hex, bold, body)
    return string.format('{\\an%d\\pos(%d,%d)\\bord0\\shad0\\fn%s\\fs%d\\b%d\\1c%s}%s', align, x, y,
        mp.get_property('osd-font') or 'sans-serif', size, bold and 1 or 0, ass_color(hex), body)
end

local function initials(name)
    local out = ''
    for word in name:gmatch('%S+') do
        local c = word:match('^[%w]')
        if c then out = out .. c:upper() end
        if #out == 2 then break end
    end
    return out ~= '' and out or name:sub(1, 1)
end

function M.shown() return shown end

function M.hide()
    shown, pending = false, false
    overlay:remove()
    mp.commandv('overlay-remove', tostring(LOGO_ID))
end

-- The logo as raw premultiplied BGRA (what overlay-add takes), converted once and
-- cached; ffmpeg can't read some (SVG), and those keep the initials.
local function logo_file(url) return util.expand(o.logo_dir) .. '/' .. util.hash(url) .. '.bgra' end

local function fetch_logo(url, file)
    if logo_fetching[file] or logo_failed[file] then return end
    logo_fetching[file] = true
    local script = 'mkdir -p "$(dirname "$2")" && curl -fsSL --max-time 8 -A Mozilla/5.0 "$1" -o "$2.src" && '
        .. 'ffmpeg -nostdin -loglevel error -y -i "$2.src" -vf "format=rgba,scale=' .. LOGO_PX .. ':' .. LOGO_PX
        .. ':force_original_aspect_ratio=decrease,pad=' .. LOGO_PX .. ':' .. LOGO_PX
        .. ':(ow-iw)/2:(oh-ih)/2:color=black@0,premultiply=inplace=1,format=bgra" -frames:v 1 -f rawvideo "$2.tmp" '
        .. '&& mv "$2.tmp" "$2"; rm -f "$2.src" "$2.tmp"'
    mp.command_native_async({ name = 'subprocess', playback_only = false, capture_stderr = true,
        args = { 'sh', '-c', script, 'sh', url, file } }, function()
        logo_fetching[file] = nil
        if utils.file_info(file) then
            if shown then M.draw() end
        else
            logo_failed[file] = true
        end
    end)
end

function M.draw()
    local current = state.current
    local url = current.url
    local pos = mp.get_property_number('playlist-pos') or -1
    local count = mp.get_property_number('playlist-count') or 0
    local dims = mp.get_property_native('osd-dimensions')
    if not url or pos < 0 or not dims or (dims.w or 0) == 0 or (dims.h or 0) == 0 then return false end
    local c = channels.info(url, current.title)
    local t = theme
    -- Laid out on a 720-high canvas, so it scales with the window.
    local H = 720
    local W = math.floor(H * dims.w / dims.h)
    overlay.res_x, overlay.res_y = W, H
    local on_now, on_next = epg.at(url)
    local bw, bh, pad, tile = math.min(560, W - 48), (on_now or on_next) and 148 or 96, 16, 64
    local x, y = 24, H - 24 - bh
    local tx = x + pad + tile + 16
    local details = { c.category }
    if c.language then details[#details + 1] = c.language end
    for _, tag in ipairs(c.tags) do details[#details + 1] = tag end
    details[#details + 1] = string.format('%d of %d', pos + 1, count)
    local name = ass_text(util.utf8_cut(c.name, 30))
    if state.favorites[url] then name = name .. '{\\1c' .. ass_color(t.accent) .. '}  ★' end
    local parts = {
        ass_rect(x, y, bw, bh, t.background, '14'),
        ass_rect(x, y, bw, 2, t.accent),
        ass_rect(x + pad, y + pad, tile, tile, t.surface),
        ass_line(tx, y + 14, 7, 30, t.accent, true, tostring(pos + 1)
            .. '{\\fs22\\1c' .. ass_color(t.foreground) .. '}   ' .. name),
        ass_line(tx, y + 60, 7, 14, t.muted, false, ass_text(table.concat(details, '  ·  '))),
        ass_rect(x + bw - pad - 52, y + pad, 52, 22, t.red),
        ass_line(x + bw - pad - 26, y + pad + 11, 5, 13, t.background, true, 'LIVE'),
    }
    -- What's on: title and times, a progress bar across the banner, and what's next.
    if on_now or on_next then
        local px, pw = x + pad, bw - 2 * pad
        if on_now then
            parts[#parts + 1] = ass_line(px, y + 102, 1, 17, t.foreground, true,
                ass_text(util.utf8_cut(on_now.title, 44)))
            parts[#parts + 1] = ass_line(x + bw - pad, y + 102, 3, 13, t.muted, false, epg.span(on_now))
            parts[#parts + 1] = ass_rect(px, y + 110, pw, 3, t.surface)
            local done = math.floor(pw * epg.progress(on_now) + 0.5)
            if done > 0 then parts[#parts + 1] = ass_rect(px, y + 110, done, 3, t.accent) end
        end
        if on_next then
            parts[#parts + 1] = ass_line(px, y + bh - 14, 1, 13, t.muted, false,
                ass_text('Next ' .. os.date('%H:%M', on_next.start) .. '  ' .. util.utf8_cut(on_next.title, 34)))
        end
    end
    local last = state.recent[2]
    if last and last ~= url then
        parts[#parts + 1] = ass_line(x + bw - pad, y + bh - 14, 3, 13, t.muted, false,
            ass_text('TAB ⇄ ' .. util.utf8_cut(channels.info(last).name, 18)))
    end
    -- the logo, or initials until (or unless) there is one
    local file = c.logo and c.logo ~= '' and logo_file(c.logo)
    local have_logo = file and utils.file_info(file)
    if have_logo then
        local scale = dims.h / H
        local d = math.floor(tile * scale)
        mp.commandv('overlay-add', tostring(LOGO_ID), tostring(math.floor((x + pad) * scale)),
            tostring(math.floor((y + pad) * scale)), file, '0', 'bgra', tostring(LOGO_PX), tostring(LOGO_PX),
            tostring(LOGO_PX * 4), tostring(d), tostring(d))
    else
        mp.commandv('overlay-remove', tostring(LOGO_ID))
        parts[#parts + 1] = ass_line(x + pad + tile / 2, y + pad + tile / 2, 5, 22, t.foreground, true,
            ass_text(initials(c.name)))
        if file then fetch_logo(c.logo, file) end
    end
    overlay.data = table.concat(parts, '\n')
    overlay:update()
    shown, pending = true, false
    return true
end

function M.show()
    if timer then timer:kill() end
    pending = not M.draw()
    timer = mp.add_timeout(o.banner_seconds, M.hide)
end

-- Redraw only if it's up (a theme change, a star, a resize), or waiting for the window.
function M.refresh()
    if shown or pending then M.draw() end
end

mp.observe_property('osd-dimensions', 'native', M.refresh)

return M
