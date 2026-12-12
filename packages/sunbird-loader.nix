{
  lib,
  stdenv,
  rustPlatform,
  clang,
  loaderSource,
}:

# libphoenix.so for x86_64 and aarch64 Linux, built from the same commit as the loader
# assets.sunbird.tools serves (upstream builds it with
# `cargo build --release -p phoenix-loader` on ubuntu-22.04).
rustPlatform.buildRustPackage (
  loaderSource.rustAttrs
  // {
    # sunhook-sys compiles shadowhook with `clang` on glibc Linux (gcc would
    # turn its 16-byte instruction write into a libatomic call).
    nativeBuildInputs = [
      clang
    ];

    cargoBuildFlags = [
      "-p"
      "phoenix-loader"
    ];

    cargoTestFlags = lib.concatMap (crate: [
      "-p"
      crate
    ]) loaderSource.desktopTestCrates;

    installPhase = ''
      runHook preInstall

      so="target/${stdenv.hostPlatform.rust.rustcTarget}/release/libphoenix.so"
      if [ ! -f "$so" ]; then
        so="target/release/libphoenix.so"
      fi
      test -f "$so"
      install -Dm555 "$so" "$out/lib/libphoenix.so"

      LC_ALL=C grep -Fq 'phoenix-version:${loaderSource.version};' "$out/lib/libphoenix.so"

      runHook postInstall
    '';

    meta = loaderSource.meta // {
      description = "Sunbird plugin runtime / access-gate loader for Linux Phoenix, built from source";
      platforms = [
        "x86_64-linux"
        "aarch64-linux"
      ];
    };
  }
)
