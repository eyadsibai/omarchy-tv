-- Key bindings and the script messages `tv --ctl` sends: remote-style channel
-- numbers, channel up/down/last, favorites, volume, and the two TVs (sound, the
-- corner TV, swapping). Bound here rather than in input.conf so TV stays
-- self-contained and out of normal playback.

local mp = require 'mp'
local utils = require 'mp.utils'
local o = require 'options'
local util = require 'util'
local channels = require 'channels'
local state = require 'state'
local banner = require 'banner'
local status = require 'status'
local menu = require 'menu'
local playback = require 'playback'

local current = state.current
local osd = util.osd

-- ---------------------------------------------------------------------------
-- Remote-style channel number entry: digits, then ENTER or a short pause
-- ---------------------------------------------------------------------------

local digits, digit_timer = '', nil

local function cancel_digit_timer()
    if digit_timer then
        digit_timer:kill()
        digit_timer = nil
    end
end

local function commit_digits()
    cancel_digit_timer()
    local n = tonumber(digits)
    digits = ''
    if not n then return end
    local count = mp.get_property_number('playlist-count') or 0
    if n < 1 or n > count then
        osd(string.format('No channel %d (1–%d)', n, count), 2)
        return
    end
    mp.commandv('playlist-play-index', tostring(n - 1))
end

local function push_digit(d)
    cancel_digit_timer()
    local count = mp.get_property_number('playlist-count') or 0
    local max_len = #tostring(math.max(count, 1))
    digits = digits .. d
    if #digits > max_len then digits = digits:sub(-max_len) end
    osd('Channel ' .. digits .. '_', o.digit_timeout + 0.2)
    if #digits >= max_len then
        commit_digits()
    else
        digit_timer = mp.add_timeout(o.digit_timeout, commit_digits)
    end
end

for d = 0, 9 do
    local s = tostring(d)
    mp.add_key_binding(s, 'tv-digit-' .. s, function() push_digit(s) end)
    mp.add_key_binding('KP' .. s, 'tv-kp-digit-' .. s, function() push_digit(s) end)
end

local function enter()
    if digits ~= '' then
        commit_digits()
    else
        menu.open_channel_menu()
    end
end

mp.add_key_binding('ENTER', 'tv-enter', enter)
mp.add_key_binding('KP_ENTER', 'tv-kp-enter', enter)
mp.add_key_binding('c', 'tv-channels', menu.open_channel_menu)
mp.add_key_binding('BS', 'tv-digit-clear', function()
    if digits ~= '' then
        cancel_digit_timer()
        digits = ''
        osd('', 0.1)
    end
end)

-- ---------------------------------------------------------------------------
-- Channels
-- ---------------------------------------------------------------------------

-- mpv's default PGUP/PGDWN seek chapters.
mp.add_key_binding('PGUP', 'tv-prev', function() mp.command('playlist-prev') end)
mp.add_key_binding('PGDWN', 'tv-next', function() mp.command('playlist-next') end)

-- TAB: back to the channel before this one, like a remote's "last" button.
local function last_channel()
    local recent = state.recent
    local url = recent[1] == current.url and recent[2] or recent[1]
    if not url or not menu.play_url(url) then osd('No earlier channel yet', 2) end
end
mp.add_key_binding('TAB', 'tv-last', last_channel)
-- s stars the channel playing (f stays fullscreen).
mp.add_key_binding('s', 'tv-star', function()
    if not current.url then return end
    local on = menu.toggle_favorite(current.url)
    if not banner.shown() then
        osd((on and '★  Starred ' or 'Unstarred ') .. channels.info(current.url, current.title).name, 2)
    end
end)
mp.add_key_binding('r', 'tv-reload', playback.reload)
mp.add_key_binding('/', 'tv-search', menu.open_all_channels)
mp.add_key_binding('Shift+ENTER', 'tv-search-alt', menu.open_all_channels)

-- For `tv --ctl` (the Omarchy bar)
mp.register_script_message('tv-menu', function() menu.open_channel_menu() end)
mp.register_script_message('tv-next', function() mp.command('playlist-next') end)
mp.register_script_message('tv-prev', function() mp.command('playlist-prev') end)
mp.register_script_message('tv-last', last_channel)
mp.register_script_message('tv-star', function() if current.url then menu.toggle_favorite(current.url) end end)
mp.register_script_message('tv-mute', function() mp.set_property_bool('mute', true) end)
mp.register_script_message('tv-unmute', function() mp.set_property_bool('mute', false) end)
mp.register_script_message('tv-quit', function() mp.command('quit') end)
mp.register_script_message('tv-play', function(n)
    local count = mp.get_property_number('playlist-count') or 0
    n = tonumber(n)
    if n and n >= 1 and n <= count then mp.commandv('playlist-play-index', tostring(n - 1)) end
end)

-- ---------------------------------------------------------------------------
-- Volume. The digits and / above take over mpv's default volume keys (9/0, / and *).
-- ---------------------------------------------------------------------------

local function volume(step)
    return function() mp.command('osd-msg-bar add volume ' .. step) end
end
mp.add_key_binding('-', 'tv-volume-down', volume(-2), { repeatable = true })
mp.add_key_binding('+', 'tv-volume-up', volume(2), { repeatable = true })
mp.add_key_binding('=', 'tv-volume-up-alt', volume(2), { repeatable = true })
-- Older mpv (0.37) doesn't know KP_ADD/KP_SUBTRACT and warns about binding them.
for _, key in ipairs(mp.get_property_native('input-key-list') or {}) do
    if key == 'KP_SUBTRACT' then
        mp.add_key_binding(key, 'tv-kp-volume-down', volume(-2), { repeatable = true })
    elseif key == 'KP_ADD' then
        mp.add_key_binding(key, 'tv-kp-volume-up', volume(2), { repeatable = true })
    end
end
-- Not 'tv-mute': binding names double as script messages, and tv-mute is the
-- message `tv --ctl mute` sends to set mute, not toggle it.
mp.add_key_binding('M', 'tv-toggle-mute', function() mp.command('osd-msg cycle mute') end)

-- ---------------------------------------------------------------------------
-- The two TVs: main and corner (tv --pip)
-- ---------------------------------------------------------------------------

-- The other TV, through the launcher; quietly nothing when it isn't open.
local function tell_other(...)
    mp.command_native_async({ name = 'subprocess', playback_only = false, capture_stderr = true,
        args = { o.launcher, o.pip and '--ctl' or '--pip-ctl', ... } }, function() end)
end

-- a: the sound moves to the other TV, or back here if this one is the quiet one,
-- so it works from whichever window has focus.
mp.add_key_binding('a', 'tv-switch-sound', function()
    local here = mp.get_property_bool('mute')   -- quiet here: the sound comes here
    mp.set_property_bool('mute', not here)
    tell_other(here and 'mute' or 'unmute')
    osd(here and '🔊  Sound from this TV' or '🔇  Sound from the other TV', 1.5)
end)

-- w: the channel playing here, in the corner TV too (mpv's w is pan-and-scan zoom).
mp.add_key_binding('w', 'tv-pip', function()
    if o.pip then
        osd('This is the corner TV — x makes it the big one', 2)
        return
    end
    local n = (mp.get_property_number('playlist-pos') or -1) + 1
    if n < 1 then osd('No channel playing', 2) return end
    menu.play_in_corner(n)
end)

-- Swapping roles (tv --swap): the main TV becomes the corner one or back. The
-- big one keeps the sound and the main one's state: last channel, recent, bar.
mp.register_script_message('tv-role', function(role)
    o.pip = role == 'pip'
    mp.set_property_bool('mute', o.pip)
    status.write_now()
    if not o.pip then
        state.remember_channel(current.url)
        state.push_recent(current.url)
        status.write_channels()
        banner.show()
    end
end)

-- Without Hyprland the windows can't trade places: trade channels instead (slower,
-- both streams reopen).
local function swap_channels()
    local f = io.open(status.other_now_file(), 'r')
    local other = f and utils.parse_json(f:read('*a'))
    if f then f:close() end
    local mine = (mp.get_property_number('playlist-pos') or -1) + 1
    if type(other) ~= 'table' or not tonumber(other.number) or mine < 1 then
        osd('No other TV open (tv --pip opens one)', 2)
        return
    end
    tell_other('play', tostring(mine))
    mp.commandv('playlist-play-index', tostring(tonumber(other.number) - 1))
end

-- x: swap the two TVs, the corner one becoming the big one with the sound.
mp.add_key_binding('x', 'tv-swap', function()
    mp.command_native_async({ name = 'subprocess', playback_only = false, capture_stderr = true,
        args = { o.launcher, '--swap' } }, function(ok, r)
        if not ok or not r or r.status ~= 0 then swap_channels() end
    end)
end)
