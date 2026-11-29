-- State shared between the modules: the channel playing, favorites, recent
-- channels and the last channel (one URL per line in the state dir).

local o = require 'options'
local util = require 'util'

local M = {
    current = { pos = nil, title = nil, url = nil },
    favorites = {},   -- url -> true
    recent = {},      -- urls, newest first
}

function M.load_lists()
    M.favorites = {}
    for _, url in ipairs(util.read_lines(util.expand(o.favorites_file))) do M.favorites[url] = true end
    M.recent = util.read_lines(util.expand(o.recent_file))
end

function M.save_favorites()
    local list = {}
    for url in pairs(M.favorites) do list[#list + 1] = url end
    table.sort(list)
    util.write_lines(util.expand(o.favorites_file), list)
end

function M.push_recent(url)
    if not url then return end
    local list = { url }
    for _, u in ipairs(M.recent) do
        if u ~= url and #list < 12 then list[#list + 1] = u end
    end
    M.recent = list
    util.write_lines(util.expand(o.recent_file), M.recent)
end

-- For the tv launcher to resume on.
function M.remember_channel(url)
    local path = util.expand(o.state_file)
    if not path or not url then return end
    local f = util.open_for_write(path)
    if f then
        f:write(url, '\n')
        f:close()
    end
end

return M
