{
  lib,
  appimageTools,
  brotli,
  fetchurl,
  gnutar,
  makeDesktopItem,
  resvg,
  runCommand,
  sources,
  # Override with an already-extracted tree (used by tests, or a local AppImage).
  contentsOverride ? null,
}:

let
  pname = "phoenix";
  inherit (sources.phoenix) version;

  src = fetchurl {
    inherit (sources.phoenix) url hash;
    name = "phoenix-${version}.distro";
  };

  contents =
    if contentsOverride != null then
      contentsOverride
    else
      runCommand "phoenix-${version}-contents"
        {
          nativeBuildInputs = [
            brotli
            gnutar
          ];
        }
        ''
          mkdir -p "$out/usr"
          brotli -dc "${src}" | tar -x -C "$out/usr" --strip-components=1 files
          printf '#!/bin/sh\nHERE="$(dirname "$(readlink -f "$0")")"\nexec "$HERE/usr/bin/discord-phoenix" "$@"\n' > "$out/AppRun"
          chmod +x "$out/AppRun"
        '';

  # Phoenix 2.0 ships no icon: Discord's logo from Simple Icons (CC0), in blurple.
  logo = fetchurl {
    url = "https://raw.githubusercontent.com/simple-icons/simple-icons/16.40.0/icons/discord.svg";
    hash = "sha256-HTZLcsnq8f430XyojNj7VBMI3A87CeKrO4JPOAs0k9U=";
  };
  icons = runCommand "com.discord.libdiscord-icons" { nativeBuildInputs = [ resvg ]; } ''
    dir=$out/share/icons/hicolor
    mkdir -p $dir/scalable/apps $dir/512x512/apps
    sed 's/<svg /<svg fill="#5865F2" /' ${logo} >$dir/scalable/apps/com.discord.libdiscord.svg
    resvg -w 512 -h 512 $dir/scalable/apps/com.discord.libdiscord.svg $dir/512x512/apps/com.discord.libdiscord.png
  '';

  desktopItem = makeDesktopItem {
    # Named after the window's app id so docks and taskbars match the window to it.
    name = "com.discord.libdiscord";
    desktopName = "Phoenix";
    comment = "Phoenix desktop client (build ${version})";
    exec = "${pname} %U";
    icon = "${icons}/share/icons/hicolor/512x512/apps/com.discord.libdiscord.png";
    categories = [
      "Network"
      "InstantMessaging"
    ];
    mimeTypes = [ "x-scheme-handler/discord" ];
    startupWMClass = "com.discord.libdiscord";
    startupNotify = true;
  };
in
appimageTools.wrapAppImage {
  inherit pname version contents;

  # Helpers the Sunbird loader shells out to or dlopens at runtime.
  # libcurl, zenity, gtk3 and xdg-utils already come with appimageTools.
  extraPkgs =
    pkgs: with pkgs; [
      (python3.withPackages (ps: [ ps.pygobject3 ])) # tray icon
      libayatana-appindicator
      gobject-introspection
      kdePackages.kdialog
      wl-clipboard
      xclip
      xsel
      libnotify
      libva # hardware video decode
      pipewire # Wayland screen sharing
      # The client plays message videos through the system's GStreamer first.
      # appimageTools only brings the core, base and ugly plugin sets, which
      # have no MP4 demuxer, H.264 parser, VA decoder, AAC decoder or HTTP
      # source, so every video fell through to the client's built-in player.
      gst_all_1.gst-plugins-good # isomp4, matroska, soup, audioparsers
      gst_all_1.gst-plugins-bad # va, videoparsersbad, hls
      gst_all_1.gst-libav # AAC, software H.264
    ];

  # Sourced inside the bubblewrap sandbox right before the AppImage runs.
  # The sunbird launcher passes the loader as SUNBIRD_PRELOAD so it is only
  # preloaded in here, not into bwrap or the outer wrapper.
  profile = ''
    export GI_TYPELIB_PATH=/usr/lib/girepository-1.0''${GI_TYPELIB_PATH:+:$GI_TYPELIB_PATH}
    if [ -n "''${SUNBIRD_PRELOAD:-}" ]; then
      export LD_PRELOAD="$SUNBIRD_PRELOAD''${LD_PRELOAD:+:$LD_PRELOAD}"
      unset SUNBIRD_PRELOAD
    fi
  '';

  extraInstallCommands = ''
    # Full hicolor set (icon name: com.discord.libdiscord). Builds up to
    # 0.1.0.2498 ship it; 2.0 builds ship none, so the generated logo fills in.
    mkdir -p $out/share
    if [ -d ${contents}/usr/share/icons ]; then
      cp -r --no-preserve=mode ${contents}/usr/share/icons $out/share/
    fi
    cp -rn --no-preserve=mode ${icons}/share/icons $out/share/
    install -Dm444 ${desktopItem}/share/applications/com.discord.libdiscord.desktop -t $out/share/applications
  '';

  passthru = { inherit src contents; };

  meta = {
    description = "Phoenix desktop client (third-party mirror build)";
    homepage = "https://sunbird.tools";
    license = lib.licenses.unfree;
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
    mainProgram = pname;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
