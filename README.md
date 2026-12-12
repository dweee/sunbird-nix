# phoenix-flake

Phoenix with the Sunbird loader, packaged for NixOS (`x86_64-linux`, and `aarch64-linux` built in CI but not run on a machine yet) and Apple Silicon macOS (`aarch64-darwin`).

The Sunbird loader is built from source on every platform, at the [sunbird-tools/sunbird][upstream] commit behind the loader upstream currently serves. On Linux, the AppImage is wrapped with `appimageTools` and preloaded the same way upstream's `sunbird-linux.sh` does it without modifying the AppImage. On Apple Silicon macOS, `sunbird` wraps an ad-hoc re-signed copy of Phoenix's `Discord Development.app` with `DYLD_INSERT_LIBRARIES` matching upstream's `sunbird-macos.sh`.

## Outputs

| Output | What it is |
| --- | --- |
| `packages.phoenix` | Plain signed client, `bin/phoenix` (`Applications/Discord Development.app` on macOS) |
| `packages.sunbird-loader` | `libphoenix.so` on Linux or `libphoenix.dylib` on macOS, built from source |
| `packages.x86_64-linux.sunbird-loader-android` | `lib/{arm64-v8a,armeabi-v7a}/libphoenix.so` plus `libshadowhook_nothing.so` for Discord's Android client, built with the NDK and `cargo ndk` |
| `packages.sunbird` (default) | `bin/sunbird`, `bin/sunbird-gate-only`, desktop entries / `.app` bundles, loader from the store |
| `packages.phoenix-overlay-toggler` | x86_64 Linux only: `bin/phoenix-overlay-toggler`, overlay lock/unlock for key bindings (see Overlay without global shortcuts); prebuilt static binary from [phoenix-overlay-toggler](https://github.com/ardishko/phoenix-overlay-toggler), pinned in `sources-toggler.json` |
| `packages.sunbird-mutable` | Same, but self-updates the loader (`$XDG_DATA_HOME/sunbird` on Linux, `~/Library/Application Support/Sunbird` on macOS), store copy as offline fallback |
| `nixosModules.default` | `programs.sunbird.enable` / `.package` (Linux), `programs.sunbird.overlayLock.enable` / `.package` |
| `homeManagerModules.default` | Same for Home Manager (Linux and Apple Silicon macOS), plus `programs.sunbird.defaultLinkHandler` on Linux. Both modules live in `nix/` |
| `overlays.default` | Adds all of the above to `pkgs` for the current platform |

## Use

```nix
# flake.nix of your system config
inputs.phoenix.url = "git+https://github.com/ardishko/sunbird-nix";

# in a NixOS module
imports = [ inputs.phoenix.nixosModules.default ];
programs.sunbird.enable = true;
# programs.sunbird.package = inputs.phoenix.packages.x86_64-linux.sunbird-mutable;
```

Or per user with Home Manager (Linux or `aarch64-darwin`):

```nix
imports = [ inputs.phoenix.homeManagerModules.default ];
programs.sunbird.enable = true;
# programs.sunbird.defaultLinkHandler = true;  # Linux only; needs xdg.mimeApps.enable = true
```

Or just the package on Linux, without a module. Add the second part too, or the client takes over link handling again (see Known limits):

```nix
{ inputs, pkgs, ... }:
let
  sunbird = inputs.phoenix.packages.${pkgs.system}.sunbird;
in
{
  home.packages = [ sunbird ];
  xdg.dataFile."applications/${sunbird.urlHandler}" = {
    source = "${sunbird}/share/applications/${sunbird.urlHandler}";
    force = true;
  };
}
```

Quick test: `nix run .` (Sunbird) / `nix run .#gate-only` / `nix run .#phoenix`.

## Overlay without global shortcuts

If your compositor has no global-shortcuts portal, bind this command to a key in its config instead:

```
phoenix-overlay-toggler toggle
```

This needs `programs.sunbird.overlayLock.enable = true`, which installs the command and keeps it connected to the client in a user service (x86_64 Linux only). Without the modules, add `packages.phoenix-overlay-toggler` yourself. The feature relies on the separate [phoenix-overlay-toggler](https://github.com/ardishko/phoenix-overlay-toggler) project.

## Loader builds

`sources-loader.json` pins one [sunbird-tools/sunbird][upstream] commit, the one `assets.sunbird.tools/version.json` names, and every platform builds `phoenix-loader` from it:

- Linux: `cargo build --release -p phoenix-loader`, like upstream's `site.yml`, with `clang` for sunhook's shadowhook. It runs upstream's desktop crate tests.
- macOS: the same build with `MACOSX_DEPLOYMENT_TARGET=13.0` and the same tests, then an ad-hoc signature.
- Android: `cargo ndk -t <abi> -P 28 --link-builtins build -p phoenix-loader` for `arm64-v8a` and `armeabi-v7a`, like upstream's `scripts/phoenix.nu`. Rust's Android standard library comes from [fenix], as in upstream's flake, and the NDK from nixpkgs' `androidenv`, which needs the Android SDK license accepted (the flake does that for this package only). Ship both files of an ABI directory in the APK.

Each build bakes in the same `phoenix-version` string (`<UTC commit date>-<short hash>`) that upstream's own build of that commit carries.

[upstream]: https://github.com/sunbird-tools/sunbird
[fenix]: https://github.com/nix-community/fenix

## Apple Silicon

`sources-darwin.json` pins the macOS ARM64 Phoenix archive:

- `packages.aarch64-darwin.phoenix` ships the stock signed `Discord Development.app` (Phoenix 2.0 took Electron Discord's development-channel names and bundle id, `com.hnc.DiscordDevelopment`) with Discord's original signature and hardened runtime verified at build time.
- `packages.aarch64-darwin.sunbird` (default) builds an ad-hoc re-signed `Applications/Sunbird.app` from `phoenix` with `Sunbird.icns` and `LSEnvironment.DYLD_INSERT_LIBRARIES` pointing at `sunbird-loader`, plus `Applications/Sunbird (access gate only).app`, `bin/sunbird`, and `bin/sunbird-gate-only`. Helpers and frameworks inside the bundle keep Discord's signatures, and the stock `phoenix` output stays untouched.
- `packages.aarch64-darwin.sunbird-mutable` keeps a self-updating copy under `~/Library/Application Support/Sunbird` like `scripts/sunbird-macos.sh`, falling back to the store-built `sunbird-loader` when offline.

## How the preload works

On Linux, `sunbird` exports `SUNBIRD_PRELOAD=<loader>` and `SUNBIRD_GATE_ONLY=1` for the gate-only entry, then runs `phoenix`. The FHS env's `/etc/profile` turns `SUNBIRD_PRELOAD` into `LD_PRELOAD` inside the bubblewrap sandbox, so the loader is not injected into bwrap or the outer wrapper. The sandbox also provides what the loader calls at runtime: `libcurl.so.4`, python3 + PyGObject + Ayatana AppIndicator (tray), zenity/kdialog (plugin file picker), wl-copy/xclip/xsel, notify-send, xdg-open.

On macOS, `Discord Development.app` ships with the hardened runtime, which ignores `DYLD_INSERT_LIBRARIES`. Following `scripts/sunbird-macos.sh`, `sunbird` ad-hoc re-signs a copy named `Sunbird.app` without the hardened runtime or restricted entitlements and sets `LSEnvironment.DYLD_INSERT_LIBRARIES` so Finder, Spotlight, Dock, and `Cmd+R` relaunches keep the loader inserted.

## Updating

Nothing binary lives in this repo. `sources.json`, `sources-linux-aarch64.json` and `sources-darwin.json` hold the Phoenix archive URLs and hashes; `sources-loader.json` holds the loader source pin and `sources-toggler.json` the phoenix-overlay-toggler release binary. Nix fetches everything at build time.

```sh
./update.sh   # scrape sunbird.tools + version.json, check the latest phoenix-overlay-toggler release, rewrite sources*.json if anything changed
```

- Phoenix: build number, URL and SHA-256 come from the sunbird.tools page for both Linux and Apple Silicon. The files themselves come from a separate mirror, so Nix checks one source against the other.
- Hold: a top-level `"hold"` (the reason) in a Phoenix sources file keeps that pin until someone removes it. Use it when a new upstream build needs packaging work first.
- Loader: `version.json` names the released loader as `<UTC commit date>-<short hash>`. The script resolves the hash to the `sunbird-tools/sunbird` commit, refuses it unless the commit date matches, and prefetches the source archive and the `sunhook-sys` git dependency from `Cargo.lock`.

`.github/workflows/update.yml` runs this on a 30-minute schedule (GitHub starts it far less often), builds Sunbird from the new pins on x86_64 Linux, on aarch64 Linux when the loader or its build changed, and on Apple Silicon macOS when the loader or the macOS build changed, and merges a PR touching only `sources*.json` when those builds pass. If no macOS runner picks the job up even after a retry, the PR stays open and the next scheduled run tries again. `.github/workflows/check.yml` builds Sunbird on both Linux architectures and on Apple Silicon macOS for every other PR and push to `master`. `.github/workflows/retry-unacquired-runners.yml` re-runs jobs GitHub cancelled because no hosted runner picked them up.

## Known limits

- Phoenix 2.0 ships no icons or desktop entry on Linux. The Sunbird entries use Sunbird's own mark (icon name `sunbird`), as `Sunbird.app` does on macOS; the plain `phoenix` entry names `com.discord.libdiscord`, which only resolves for builds that still ship it.
- Upstream's launcher kills an already running Phoenix that was started without Sunbird. This one does not: quit the plain client first.
- In-app "Apply Updates" in Sunbird cannot replace the store copy in `pinned` mode. Use `sunbird-mutable` if you want that.
- On macOS, stripping Discord's restricted entitlements on the ad-hoc signed copy means macOS keychain/app-group sharing with stock Discord Phoenix is unavailable, so Sunbird may ask you to log in once. Phoenix 2.0 also changed the bundle id, so moving from 0.1.0.2498 may ask again.
- On Linux, the client registers itself as the link handler on every launch, writing its own URL-handler entry into `~/.local/share/applications` that points at its bare binary (no sandbox, no loader) and resetting `mimeapps.list`. Both modules put their own file at that path, which makes the client leave it alone. With just the package, add the `xdg.dataFile` lines shown under Use.
- `tests/fake-appimage.nix` is a stand-in AppRun used to check the env and preload path without the real AppImage.
