# Home Manager module: programs.omarchy-tv.
#
#   imports = [ inputs.omarchy-tv.homeManagerModules.default ];
#   programs.omarchy-tv = {
#     enable = true;
#     playlist = ./tv.m3u;        # optional: linked to ~/.config/tv/tv.m3u
#     checkTimer = true;          # optional: weekly prune / revive, with a notification
#   };
#
# The bar widget still has to go on the bar once (`omarchy bar put eyad.tv`), and
# hyprland.lua has to load the Hyprland drop-in:
#   require("default.hypr.require_optional").module("hypr.tv")
self:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.programs.omarchy-tv;
  share = "${cfg.package}/share/omarchy-tv";
in
{
  options.programs.omarchy-tv = {
    enable = lib.mkEnableOption "omarchy-tv, live IPTV in mpv";
    package = lib.mkOption {
      type = lib.types.package;
      default = self.packages.${pkgs.stdenv.hostPlatform.system}.default;
      defaultText = lib.literalExpression "omarchy-tv.packages.\${system}.default";
      description = "The omarchy-tv package.";
    };
    playlist = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = "An M3U playlist to link to ~/.config/tv/tv.m3u. Leave null to manage that file yourself.";
    };
    barWidget = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Link the Omarchy bar widget (eyad.tv) into ~/.config/omarchy/plugins.";
    };
    hyprland = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Link the Hyprland rules and keys to ~/.config/hypr/tv.lua (hyprland.lua loads it).";
    };
    checkTimer = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Probe the channels weekly: prune dead ones, revive ones that came back, and notify.";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [ cfg.package ];

    xdg.configFile = lib.mkMerge [
      (lib.mkIf cfg.barWidget {
        "omarchy/plugins/eyad.tv" = {
          source = "${share}/omarchy-plugin/eyad.tv";
          recursive = true;
        };
      })
      (lib.mkIf cfg.hyprland { "hypr/tv.lua".source = "${share}/hypr/tv.lua"; })
      (lib.mkIf (cfg.playlist != null) { "tv/tv.m3u".source = cfg.playlist; })
    ];

    systemd.user.services.tv-check = lib.mkIf cfg.checkTimer {
      Unit.Description = "Probe the TV channels, prune dead ones and revive ones that came back";
      Service = {
        Type = "oneshot";
        ExecStart = "${cfg.package}/bin/tv-check --dead --prune --revive --notify";
        Nice = 10;
      };
    };
    systemd.user.timers.tv-check = lib.mkIf cfg.checkTimer {
      Unit.Description = "Weekly TV channel check";
      Timer = {
        OnCalendar = "weekly";
        Persistent = true;
        RandomizedDelaySec = "1h";
      };
      Install.WantedBy = [ "timers.target" ];
    };
  };
}
