-- luacheck config for the mpv script (.config/mpv/tv/tv/). mpv runs Lua 5.1 / LuaJIT
-- and provides its API through require 'mp', so no extra globals are needed.
std = "luajit"
max_line_length = 140

-- The Hyprland drop-in (.config/hypr/tv.lua) runs in Omarchy's hyprland.lua, which
-- provides `o` (its helpers) and may set `tv_bindings = false` before loading it.
files[".config/hypr/tv.lua"] = { read_globals = { "o", "tv_bindings" } }
