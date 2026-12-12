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
  # crate, so fetch the revision Cargo.lock names (sunhookHash is the hash of
  # that whole checkout) and put shadowhook where the build script looks.
  # update.sh copies that revision and the vendor hash into
  # sources-loader.json, so evaluation never reads the fetched Cargo.lock
  # (import-from-derivation, which Flakey's builders disallow).
  sunhookSrc = fetchFromGitHub {
    owner = loader.sunhookOwner;
    repo = loader.sunhookRepo;
    rev = loader.sunhookRev;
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

    inherit (loader) cargoHash;

    # rusqlite's `bundled` feature compiles SQLite into the loader, as in
    # upstream's builds. cargoSetupHook would otherwise export
    # LIBSQLITE3_SYS_USE_PKG_CONFIG=1 (and friends) and link the system library.
    dontCargoUseSystemLibs = true;

    # sunhook-sys's build script reads <crate>/../../shadowhook. Link it there
    # in the vendor copy cargoSetupHook made in $NIX_BUILD_TOP during postUnpack
    # (fetchCargoVendor nests git crates one level down, under source-git-<n>/).
    # The hook unsets $cargoDepsCopy after postPatch, so find the copy by name.
    preConfigure = ''
      vendor="$NIX_BUILD_TOP/$(stripHash "$cargoDeps")"
      linked=
      for crate in "$vendor"/sunhook-sys-* "$vendor"/*/sunhook-sys-*; do
        [ -d "$crate" ] || continue
        parent=$(dirname "$(dirname "$crate")")
        chmod u+w "$parent"
        ln -sfn ${sunhookSrc}/shadowhook "$parent/shadowhook"
        linked=1
      done
      if [ -z "$linked" ]; then
        echo "sunhook-sys crate not found in $vendor" >&2
        exit 1
      fi
    '';

    # crates/runtime/build.rs reads PHOENIX_VERSION from `git log`, falling back
    # to "0" when built from a source archive without .git. Bake in the same
    # date-hash version upstream's own build of this commit carries.
    postPatch = ''
      substituteInPlace crates/runtime/build.rs \
        --replace-fail '"0"' '"${loader.version}"'

      # Upstream a5b4e73 (after 2026.12.10.1147-771cf46b9): the test's word
      # arrays were inferred as i32, so it read past them and failed on macOS.
      # Applied only while the source still has the old line.
      if grep -qF 'for vec in [[3, 16, 3], [99, 16, 99]]' crates/runtime-desktop/src/builtins.rs; then
        substituteInPlace crates/runtime-desktop/src/builtins.rs \
          --replace-fail 'for vec in [[3, 16, 3], [99, 16, 99]]' 'for vec in [[3_usize, 16, 3], [99, 16, 99]]'
      fi
    '';
  };

  meta = {
    homepage = "https://github.com/${loader.owner}/${loader.repo}";
    license = lib.licenses.eupl12;
    sourceProvenance = [ lib.sourceTypes.fromSource ];
  };
}
