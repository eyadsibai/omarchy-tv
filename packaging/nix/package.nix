# The same layout as the Arch package (packaging/arch/PKGBUILD). mpv, ffmpeg and
# curl come from the system: on Omarchy, pacman owns the player and its GPU stack,
# and a Nix mpv would bring its own. Only Python is pinned, for tv-check.
{
  lib,
  stdenvNoCC,
  python3,
}:
stdenvNoCC.mkDerivation {
  pname = "omarchy-tv";
  version = (lib.importJSON ../../.config/omarchy/plugins/eyad.tv/manifest.json).version;

  src = lib.cleanSourceWith {
    src = ../..;
    filter =
      path: type:
      let
        rel = lib.removePrefix (toString ../.. + "/") (toString path);
      in
      !(
        lib.hasPrefix ".git/" rel
        || rel == ".git"
        || lib.hasPrefix "tests" rel
        || lib.hasPrefix "result" rel
      );
  };

  dontBuild = true;

  installPhase = ''
    runHook preInstall
    share=$out/share/omarchy-tv

    install -Dm755 .local/bin/tv $out/bin/tv
    substituteInPlace $out/bin/tv --replace-fail "python3 -" "${python3.interpreter} -"
    install -Dm755 .local/bin/tv-check $out/bin/tv-check
    sed -i '1s|.*|#!${python3.interpreter}|' $out/bin/tv-check

    install -Dm644 .config/mpv/tv/tv.conf $share/mpv/tv.conf
    install -Dm644 -t $share/mpv/tv .config/mpv/tv/tv/*.lua
    install -Dm644 -t $share/omarchy-plugin/eyad.tv .config/omarchy/plugins/eyad.tv/*.{json,qml}
    install -Dm644 -t $share/omarchy-plugin/eyad.tv/i18n .config/omarchy/plugins/eyad.tv/i18n/*.json
    install -Dm644 .config/hypr/tv.lua $share/hypr/tv.lua
    install -Dm644 examples/tv.m3u $share/examples/tv.m3u

    install -Dm644 .local/share/applications/TV.desktop $out/share/applications/omarchy-tv.desktop
    substituteInPlace $out/share/applications/omarchy-tv.desktop --replace-fail "Icon=tv" "Icon=omarchy-tv"
    install -Dm644 .local/share/icons/hicolor/scalable/apps/tv.svg \
      $out/share/icons/hicolor/scalable/apps/omarchy-tv.svg
    install -Dm644 README.md CHANGELOG.md -t $out/share/doc/omarchy-tv
    runHook postInstall
  '';

  meta = {
    description = "Live IPTV player for mpv: channel menus, a programme guide, dead-channel pruning, a corner TV and an Omarchy bar widget";
    homepage = "https://github.com/eyadsibai/omarchy-tv";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    mainProgram = "tv";
  };
}
