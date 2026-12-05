-- omarchy-tv's Hyprland window rules and keys, for Omarchy 4.6+ (hyprland.lua).
-- Load it from ~/.config/hypr/hyprland.lua, after Omarchy's defaults:
--
--   require("default.hypr.require_optional").module("hypr.tv")
--
-- require_optional skips it quietly if omarchy-tv is ever removed. The Arch
-- package ships it as /usr/share/omarchy-tv/hypr/tv.lua: link that to
-- ~/.config/hypr/tv.lua. To keep the rules but not the keys, set
-- `tv_bindings = false` before the require.

-- TV is tiled like any other window, and never see-through.
o.window({ class = "^(mpv-tv)$" }, { opacity = "1.0 override 1.0 override" })

-- The corner TV (tv --pip): floating, pinned to the top right of every workspace,
-- and it doesn't take focus from what you're doing when it opens.
o.window({ class = "^(mpv-tv-pip)$" }, {
  float = true,
  pin = true,
  size = { 480, 270 },
  keep_aspect_ratio = true,
  border_size = 0,
  -- the size itself, not window_w/h: those are still the window's own size when this runs
  move = { "(monitor_w-480-40)", "(monitor_h*0.04)" },
  no_initial_focus = true,
  opacity = "1.0 override 1.0 override",
})

if tv_bindings ~= false then
  -- Channel search in the bar while TV runs (TV's own menu without the bar
  -- widget); starts TV when it isn't running.
  o.bind("SUPER + ALT + T", "TV channels", o.launch("tv --toggle"))
  -- The corner TV and the main one trade places, the sound going with the big one.
  o.bind("SUPER + ALT + SHIFT + T", "Swap the two TVs", "tv --swap")
end
