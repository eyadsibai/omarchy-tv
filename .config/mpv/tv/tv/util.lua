-- Small helpers shared by the other modules: paths, OSD, state files, text.

local mp = require 'mp'
local o = require 'options'

local M = {}

function M.expand(path)
    if not path or path == '' then return nil end
    return mp.command_native({ 'expand-path', path })
end

function M.osd(text, seconds)
    mp.osd_message(text, seconds or o.osd_seconds)
end

function M.trim(s)
    return (s:gsub('^%s+', ''):gsub('%s+$', ''))
end

function M.open_for_write(path)
    local f = io.open(path, 'w')
    if not f then
        -- First run: create the state dir (synchronously; 'run' is async) and retry.
        local dir = path:match('^(.*)/[^/]+$')
        if dir then
            mp.command_native({ name = 'subprocess', args = { 'mkdir', '-p', dir }, playback_only = false })
            f = io.open(path, 'w')
        end
    end
    return f
end

-- Replace state files via a sibling temp file so bar readers never see a
-- half-written JSON payload.
function M.write_atomic(path, content)
    local tmp = path .. '.tmp.' .. tostring(mp.get_property_number('pid') or 0)
    local f = M.open_for_write(tmp)
    if not f then return false end
    local ok = f:write(content)
    f:close()
    if not ok or not os.rename(tmp, path) then
        os.remove(tmp)
        return false
    end
    return true
end

-- Nonblank lines, trimmed.
function M.read_lines(path)
    local lines = {}
    local f = path and io.open(path, 'r')
    if not f then return lines end
    for raw in f:lines() do
        local line = M.trim(raw)
        if line ~= '' then lines[#lines + 1] = line end
    end
    f:close()
    return lines
end

function M.write_lines(path, lines)
    local f = path and M.open_for_write(path)
    if not f then return end
    for _, line in ipairs(lines) do f:write(line, '\n') end
    f:close()
end

function M.utf8_cut(s, n)
    if #s <= n then return s end
    while n > 0 and s:byte(n + 1) and s:byte(n + 1) >= 0x80 and s:byte(n + 1) < 0xC0 do n = n - 1 end
    return s:sub(1, n) .. '…'
end

function M.hash(s)
    local h = 5381
    for i = 1, #s do h = (h * 33 + s:byte(i)) % 4294967296 end
    return string.format('%08x', h)
end

return M
