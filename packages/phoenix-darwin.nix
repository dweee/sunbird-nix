{
  lib,
  stdenvNoCC,
  brotli,
  fetchurl,
  sources,
}:

let
  source = sources.phoenix;
  # Since 2.0.101321 the stable archive ships "Discord.app" with executable
  # "Discord" and bundle id com.hnc.Discord (files/discord-packaging.json).
  # Earlier 2.0 builds used Electron Discord's development-channel names
  # ("Discord Development", com.hnc.DiscordDevelopment); builds up to 0.1.0.2498
  # were "Discord Phoenix.app", "Discord" and com.discord.DesktopGpui.
  appName = "Discord.app";
  executable = "Discord";
  bundleId = "com.hnc.Discord";
in
stdenvNoCC.mkDerivation {
  pname = "phoenix";
  inherit (source) version;

  src = fetchurl {
    inherit (source) url hash;
    name = "phoenix-${source.version}-arm64.distro";
  };

  nativeBuildInputs = [ brotli ];

  dontUnpack = true;
  # Store fixups can invalidate the signatures of the app and its helpers.
  dontFixup = true;

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/Applications" "$out/bin"
    brotli -dc "$src" | tar -x -C "$out/Applications" --strip-components=1 -- "files/${appName}"
    app="$out/Applications/${appName}"
    test -x "$app/Contents/MacOS/${executable}"
    test "$(/usr/bin/plutil -extract CFBundleExecutable raw "$app/Contents/Info.plist")" = "${executable}"
    short_ver="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")"
    build_ver="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app/Contents/Info.plist")"
    test "''${short_ver}.''${build_ver}" = "${source.version}" -o "''${build_ver}" = "${source.version}"
    /usr/bin/codesign --verify --strict --deep "$app"
    /usr/bin/codesign --verify --strict \
      -R='anchor apple generic and identifier "${bundleId}" and certificate leaf[subject.OU] = "53Q6R32WPB"' "$app"

    cat > "$out/bin/phoenix" <<LAUNCHER
    #!${stdenvNoCC.shell}
    exec /usr/bin/open -a "$app" "\$@"
    LAUNCHER
    chmod +x "$out/bin/phoenix"

    runHook postInstall
  '';

  passthru = {
    inherit appName executable bundleId;
  };

  meta = {
    description = "Signed Phoenix desktop client for Apple Silicon";
    homepage = "https://sunbird.tools";
    license = lib.licenses.unfree;
    platforms = [ "aarch64-darwin" ];
    mainProgram = "phoenix";
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
