{
  description = "omarchy-tv: live IPTV in mpv, with a corner TV, a programme guide and an Omarchy bar widget";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAll = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
    in
    {
      packages = forAll (pkgs: rec {
        omarchy-tv = pkgs.callPackage ./packaging/nix/package.nix { };
        default = omarchy-tv;
      });

      # programs.omarchy-tv: the package, the bar widget, the Hyprland drop-in, a
      # playlist and the weekly channel check. See packaging/nix/home-manager.nix.
      homeManagerModules.default = import ./packaging/nix/home-manager.nix self;

      formatter = forAll (pkgs: pkgs.nixfmt);
    };
}
