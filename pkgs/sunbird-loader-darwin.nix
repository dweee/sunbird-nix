{
  lib,
  stdenv,
  rustPlatform,
  loaderSource,
}:

rustPlatform.buildRustPackage (
  loaderSource.rustAttrs
  // {
    cargoBuildFlags = [
      "-p"
      "phoenix-loader"
    ];

    # Upstream's macOS test set (.github/workflows/check.yml).
    cargoTestFlags = lib.concatMap (crate: [
      "-p"
      crate
    ]) loaderSource.desktopTestCrates;

    # Upstream's site.yml builds the release dylib with this deployment target.
    env.MACOSX_DEPLOYMENT_TARGET = "13.0";

    installPhase = ''
      runHook preInstall

      dylib="target/${stdenv.hostPlatform.rust.rustcTarget}/release/libphoenix.dylib"
      if [ ! -f "$dylib" ]; then
        dylib="target/release/libphoenix.dylib"
      fi
      test -f "$dylib"

      install -Dm555 "$dylib" "$out/lib/libphoenix.dylib"

      /usr/bin/file -b "$out/lib/libphoenix.dylib" | grep -Fq 'Mach-O 64-bit dynamically linked shared library arm64'
      LC_ALL=C /usr/bin/grep -Fq 'phoenix-version:${loaderSource.version};' "$out/lib/libphoenix.dylib"

      runHook postInstall
    '';

    # Set a clean store install_name (cargo embeds the build-dir path) and re-sign
    # after Darwin fixups so AMFI accepts the final Mach-O without complaints,
    # matching upstream's macOS release step.
    postFixup = ''
      chmod u+w "$out/lib/libphoenix.dylib"
      install_name_tool -id "$out/lib/libphoenix.dylib" "$out/lib/libphoenix.dylib"
      /usr/bin/codesign --force --sign - "$out/lib/libphoenix.dylib"
      chmod a-w "$out/lib/libphoenix.dylib"
      /usr/bin/codesign --verify --strict "$out/lib/libphoenix.dylib"
    '';

    meta = loaderSource.meta // {
      description = "Sunbird plugin runtime / access-gate loader for macOS Phoenix, built from source";
      platforms = [ "aarch64-darwin" ];
    };
  }
)
