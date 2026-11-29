{
  lib,
  fetchFromGitHub,
  loader,
}:

# Shared source pin for every sunbird-loader build (Linux, macOS, Android).
# sources-loader.json names the sunbird-tools/sunbird commit behind the loader
# that assets.sunbird.tools currently serves (version.json's "loader" field).
let
  src = fetchFromGitHub {
    inherit (loader)
      owner
      repo
      rev
      hash
      ;
  };

  # sunhook-sys's build script compiles shadowhook from ../../shadowhook, a
  # sibling of the crate in the sunhook repository. Cargo vendors only the
  # crate, so fetch the same revision Cargo.lock names (sunhookHash is the hash
  # of that whole checkout) and put shadowhook where the build script looks.
  sunhookLock = lib.findFirst (
    pkg: pkg.name == "sunhook-sys"
  ) (throw "sunhook-sys not found in Cargo.lock") (lib.importTOML "${src}/Cargo.lock").package;
  sunhookParts =
    let
      parts = builtins.match "git\\+https://github\\.com/([^/]+)/([^/?#]+)(\\?[^#]*)?#([0-9a-f]+)" sunhookLock.source;
    in
    if parts == null then throw "unexpected sunhook-sys source: ${sunhookLock.source}" else parts;
  sunhookSrc = fetchFromGitHub {
    owner = builtins.elemAt sunhookParts 0;
    repo = lib.removeSuffix ".git" (builtins.elemAt sunhookParts 1);
    rev = builtins.elemAt sunhookParts 3;
    hash = loader.sunhookHash;
  };
in
{
  inherit (loader) version;
  inherit src sunhookSrc;

  # Crates upstream tests on desktop (check.yml's macOS job runs this set).
  desktopTestCrates = [
    "phoenix-hook"
    "phoenix-sigs"
    "phoenix-runtime"
    "phoenix-runtime-desktop"
    "phoenix-ui-desktop"
    "phoenix-loader"
  ];

  # Attributes every loader build shares; recipes merge their own on top.
  rustAttrs = {
    pname = "sunbird-loader";
    inherit (loader) version;
    inherit src;

    cargoLock = {
      lockFile = "${src}/Cargo.lock";
      outputHashes = {
        "sunhook-sys-0.1.0" = loader.sunhookHash;
      };
    };

    # rusqlite's `bundled` feature compiles SQLite into the loader, as in
    # upstream's builds. cargoSetupHook would otherwise export
    # LIBSQLITE3_SYS_USE_PKG_CONFIG=1 (and friends) and link the system library.
    dontCargoUseSystemLibs = true;

    # Runs in $NIX_BUILD_TOP, next to the copied cargo-vendor-dir.
    postUnpack = ''
      if [ -d ${sunhookSrc}/shadowhook ]; then
        ln -s ${sunhookSrc}/shadowhook shadowhook
      fi
    '';

    # crates/runtime/build.rs reads PHOENIX_VERSION from `git log`, falling back
    # to "0" when built from a source archive without .git. Bake in the same
    # date-hash version upstream's own build of this commit carries.
    postPatch = ''
      substituteInPlace crates/runtime/build.rs \
        --replace-fail '"0"' '"${loader.version}"'
    '';
  };

  meta = {
    homepage = "https://github.com/${loader.owner}/${loader.repo}";
    license = lib.licenses.eupl12;
    sourceProvenance = [ lib.sourceTypes.fromSource ];
  };
}
