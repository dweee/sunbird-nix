{
  lib,
  makeRustPlatform,
  androidenv,
  cargo-ndk,
  llvmPackages,
  fenix,
  loaderSource,
  # Upstream's CI and scripts/phoenix.nu build against API level 28.
  apiLevel ? 28,
}:

# libphoenix.so for Discord's Android client, built the way upstream does it
# (`cargo ndk -t <abi> -P 28 --link-builtins build -p phoenix-loader`). Each ABI
# directory also gets libshadowhook_nothing.so, which sunhook dlopen()s by
# basename, so both files have to ship in the APK together.
let
  abis = [
    {
      android = "arm64-v8a";
      rust = "aarch64-linux-android";
    }
    {
      android = "armeabi-v7a";
      rust = "armv7-linux-androideabi";
    }
  ];

  # nixpkgs ships no prebuilt Android standard library; upstream's flake takes
  # it from fenix as well.
  toolchain = fenix.combine (
    [
      fenix.stable.cargo
      fenix.stable.rustc
    ]
    ++ map (abi: fenix.targets.${abi.rust}.stable.rust-std) abis
  );
  rustPlatform = makeRustPlatform {
    cargo = toolchain;
    rustc = toolchain;
  };

  ndk = androidenv.composeAndroidPackages {
    includeNDK = true;
    platformVersions = [ ];
    buildToolsVersions = [ ];
    includeEmulator = false;
    includeSources = false;
    includeSystemImages = false;
  };
  ndkRoot = "${ndk.ndk-bundle}/libexec/android-sdk/ndk/${ndk.ndk-bundle.version}";
  sysroot = "${ndkRoot}/toolchains/llvm/prebuilt/linux-x86_64/sysroot";
in
rustPlatform.buildRustPackage (
  loaderSource.rustAttrs
  // {
    pname = "sunbird-loader-android";

    nativeBuildInputs = [
      cargo-ndk
    ];

    env = {
      ANDROID_NDK_HOME = ndkRoot;
      ANDROID_NDK_ROOT = ndkRoot;
      LIBCLANG_PATH = "${lib.getLib llvmPackages.libclang}/lib";
    }
    // lib.listToAttrs (
      map (
        abi:
        lib.nameValuePair "BINDGEN_EXTRA_CLANG_ARGS_${abi.rust}" "--target=${abi.rust}${toString apiLevel} --sysroot=${sysroot}"
      ) abis
    );

    dontCargoBuild = true;
    dontCargoInstall = true;
    # Cross-compiled for a phone; nothing here can run the tests.
    doCheck = false;
    # The NDK's own tools already produced the final Android ELF files.
    dontFixup = true;

    buildPhase = ''
      runHook preBuild
      ${lib.concatMapStringsSep "\n" (abi: ''
        cargo ndk -t ${abi.android} -P ${toString apiLevel} --link-builtins \
          build --frozen --release -p phoenix-loader
      '') abis}
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      ${lib.concatMapStringsSep "\n" (abi: ''
        install -Dm444 target/${abi.rust}/release/libphoenix.so $out/lib/${abi.android}/libphoenix.so
        install -Dm444 target/${abi.rust}/release/libshadowhook_nothing.so \
          $out/lib/${abi.android}/libshadowhook_nothing.so
        LC_ALL=C grep -Fq 'phoenix-version:${loaderSource.version};' $out/lib/${abi.android}/libphoenix.so
      '') abis}
      runHook postInstall
    '';

    meta = loaderSource.meta // {
      description = "Sunbird plugin runtime loader for Discord's Android client (arm64-v8a, armeabi-v7a), built from source";
      platforms = [ "x86_64-linux" ];
    };
  }
)
