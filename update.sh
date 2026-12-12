#!/usr/bin/env nix-shell
#!nix-shell -i bash -p curl jq python3 nix git
# Refresh sources.json (x86_64 Linux Phoenix), sources-linux-aarch64.json
# (aarch64 Linux Phoenix), sources-darwin.json (Apple Silicon Phoenix) and
# sources-loader.json (the loader source every platform builds)
# from upstream. No binaries are stored in the repo, only URLs/revisions and
# hashes; Nix fetches everything at build time.
#
# Phoenix: build ID, URL and SHA-256 are scraped from sunbird.tools for
#          both linux-x64 and macos-arm64 (the hash comes from Sunbird, the
#          file from the mirror, so Nix checks one against the other). Build
#          IDs are not always numbers: Linux builds are named like gbd95647.
# Loader:  assets.sunbird.tools/version.json names the released loader as
#          <UTC commit date>-<short hash>. The short hash is resolved to the
#          sunbird-tools/sunbird commit, its date is checked against the
#          version, and the GitHub source archive and the sunhook-sys git
#          dependency from Cargo.lock are prefetched. The sunhook revision and
#          the cargo vendor hash are recorded so evaluation never reads the
#          fetched Cargo.lock.
#
# Toggler: phoenix-overlay-toggler's latest GitHub release, whose CI attaches a
#          static x86_64 binary (sources-toggler.json). Downloaded here only to
#          hash a new release.
#
# Exit code 0 with "unchanged" on stdout means there was nothing to do.
set -euo pipefail
cd "$(dirname "$0")"

manifest=${SUNBIRD_MANIFEST:-https://update.sunbird.tools/discord.json}
site=${SUNBIRD_SITE:-https://assets.sunbird.tools}
loader_repo=${SUNBIRD_LOADER_REPO:-sunbird-tools/sunbird}

gh_api() {
  local -a headers=(-H "Accept: application/vnd.github+json" -H "X-GitHub-Api-Version: 2022-11-28")
  if [ -n "${GITHUB_TOKEN:-}" ]; then
    headers+=(-H "Authorization: Bearer ${GITHUB_TOKEN}")
  fi
  curl -fsSL --proto =https "${headers[@]}" "$1"
}

manifest_json=$(curl -fsSL --proto =https "$manifest")
{
  read -r linux_build linux_url linux_hex
  read -r linux_arm_build linux_arm_url linux_arm_hex
  read -r darwin_build darwin_url darwin_hex
} < <(printf %s "$manifest_json" | python3 -I -c '
import json, re, sys
data = json.load(sys.stdin)
distros = data.get("distros") or {}
for key in ("linux-x86_64", "linux-aarch64", "macos-aarch64"):
    entry = distros.get(key)
    if not isinstance(entry, dict):
        sys.exit(f"missing distro entry {key}")
    version = str(entry.get("version") or "")
    url = str(entry.get("url") or "")
    sha = str(entry.get("sha256") or "")
    if not re.fullmatch(r"[0-9A-Za-z][0-9A-Za-z._-]*", version):
        sys.exit(f"invalid version for {key}: {version}")
    if not url.startswith("https://"):
        sys.exit(f"non-https url for {key}: {url}")
    if not re.fullmatch(r"[0-9a-f]{64}", sha):
        sys.exit(f"invalid sha256 for {key}: {sha}")
    print(version, url, sha)
')

linux_phoenix_hash=$(nix --extra-experimental-features nix-command hash convert --hash-algo sha256 --to sri "$linux_hex")
linux_arm_phoenix_hash=$(nix --extra-experimental-features nix-command hash convert --hash-algo sha256 --to sri "$linux_arm_hex")
darwin_phoenix_hash=$(nix --extra-experimental-features nix-command hash convert --hash-algo sha256 --to sri "$darwin_hex")

new_linux=$(jq -n --arg pv "$linux_build" --arg pu "$linux_url" --arg ph "$linux_phoenix_hash" \
  '{phoenix: {version: $pv, url: $pu, hash: $ph}}')
new_linux_arm=$(jq -n --arg pv "$linux_arm_build" --arg pu "$linux_arm_url" --arg ph "$linux_arm_phoenix_hash" \
  '{phoenix: {version: $pv, url: $pu, hash: $ph}}')
new_darwin=$(jq -n --arg pv "$darwin_build" --arg pu "$darwin_url" --arg ph "$darwin_phoenix_hash" \
  '{phoenix: {version: $pv, url: $pu, hash: $ph}}')

# --- Loader source (sources-loader.json) ---
loader_ver=$(curl -fsSL --proto =https "$site/version.json" | jq -er .loader)
if ! [[ "$loader_ver" =~ ^[0-9]{4}\.[0-9]{2}\.[0-9]{2}\.[0-9]{4}-([0-9a-f]{7,40})$ ]]; then
  echo "unexpected loader version in version.json: $loader_ver" >&2
  exit 1
fi
loader_short=${BASH_REMATCH[1]}

if [ "$loader_ver" = "$(jq -r .version sources-loader.json)" ]; then
  new_loader=$(jq . sources-loader.json)
else
  commit_json=$(gh_api "https://api.github.com/repos/${loader_repo}/commits/${loader_short}")
  loader_rev=$(printf %s "$commit_json" | jq -er .sha)
  commit_date=$(printf %s "$commit_json" | jq -er '.commit.committer.date // .commit.author.date')
  expected_ver=$(python3 -I -c '
import datetime, sys
dt = datetime.datetime.fromisoformat(sys.argv[1].replace("Z", "+00:00")).astimezone(datetime.timezone.utc)
print(f"{dt:%Y.%m.%d.%H%M}-{sys.argv[2][:len(sys.argv[3])]}")
' "$commit_date" "$loader_rev" "$loader_short")
  if [ "$expected_ver" != "$loader_ver" ]; then
    echo "version.json names $loader_ver, but ${loader_repo}@${loader_rev} is $expected_ver" >&2
    exit 1
  fi

  prefetch_json=$(nix --extra-experimental-features "nix-command flakes" flake prefetch --json \
    "github:${loader_repo}/${loader_rev}")
  loader_hash=$(printf %s "$prefetch_json" | jq -er .hash)
  loader_store_path=$(printf %s "$prefetch_json" | jq -er .storePath)

  read -r sunhook_url sunhook_rev < <(python3 -I -c '
import sys, tomllib
with open(sys.argv[1], "rb") as fh:
    data = tomllib.load(fh)
for pkg in data.get("package", []):
    src = pkg.get("source", "")
    if pkg.get("name") == "sunhook-sys" and src.startswith("git+") and "#" in src:
        url, rev = src[4:].split("#", 1)
        print(url, rev)
        sys.exit(0)
sys.exit("sunhook-sys git source not found in Cargo.lock")
' "${loader_store_path}/Cargo.lock")

  sunhook_hash=$(nix --extra-experimental-features "nix-command flakes" flake prefetch --json \
    "git+${sunhook_url}?rev=${sunhook_rev}" | jq -er .hash)

  if ! [[ "$sunhook_url" =~ ^https://github\.com/([^/]+)/([^/?#]+)$ ]]; then
    echo "unexpected sunhook-sys source: $sunhook_url" >&2
    exit 1
  fi
  sunhook_owner=${BASH_REMATCH[1]}
  sunhook_repo=${BASH_REMATCH[2]%.git}

  # The vendored crate set, hashed with the nixpkgs this flake locks. Recording
  # it (and the sunhook revision above) keeps evaluation free of reads from the
  # fetched source.
  nixpkgs_ref=$(jq -er '.nodes[.nodes.root.inputs.nixpkgs].locked | "github:\(.owner)/\(.repo)/\(.rev)"' flake.lock)
  cargo_hash=$(nix --extra-experimental-features "nix-command flakes" build --no-link --impure --expr "
    let pkgs = import (builtins.getFlake \"${nixpkgs_ref}\") { system = builtins.currentSystem; };
    in pkgs.rustPlatform.fetchCargoVendor { src = ${loader_store_path}; hash = pkgs.lib.fakeHash; }
  " 2>&1 | sed -n 's/^ *got: *\(sha256-[A-Za-z0-9+\/=]*\)$/\1/p' | head -n1 || true)
  if [ -z "$cargo_hash" ]; then
    echo "could not compute the loader's cargo vendor hash" >&2
    exit 1
  fi

  new_loader=$(jq -n \
    --arg v "$loader_ver" --arg o "${loader_repo%%/*}" --arg r "${loader_repo#*/}" \
    --arg rev "$loader_rev" --arg h "$loader_hash" --arg sh "$sunhook_hash" \
    --arg so "$sunhook_owner" --arg sr "$sunhook_repo" --arg srev "$sunhook_rev" \
    --arg ch "$cargo_hash" \
    '{version: $v, owner: $o, repo: $r, rev: $rev, hash: $h, sunhookHash: $sh,
      sunhookOwner: $so, sunhookRepo: $sr, sunhookRev: $srev, cargoHash: $ch}')
fi

# --- phoenix-overlay-toggler (static binary from its releases) ---
toggler_repo=${TOGGLER_REPO:-https://github.com/ardishko/phoenix-overlay-toggler}
# releases/latest redirects to the newest tag (no API, so no rate limit).
toggler_tag=$(curl -fsSI --proto =https "$toggler_repo/releases/latest" | tr -d '\r' | sed -n 's#^location: .*/releases/tag/##Ip')
[[ $toggler_tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "unexpected phoenix-overlay-toggler release: '$toggler_tag'" >&2; exit 1; }
toggler_ver=${toggler_tag#v}
toggler_url=$toggler_repo/releases/download/$toggler_tag/phoenix-overlay-toggler-x86_64-linux
if [ "$toggler_ver" = "$(jq -r '.toggler.version // empty' sources-toggler.json)" ]; then
  toggler_hash=$(jq -r .toggler.hash sources-toggler.json)
else
  toggler_hash=$(nix --extra-experimental-features nix-command store prefetch-file --json "$toggler_url" | jq -r .hash)
fi
new_toggler=$(jq -n --arg v "$toggler_ver" --arg u "$toggler_url" --arg h "$toggler_hash" \
  '{toggler: {version: $v, url: $u, hash: $h}}')

# A Phoenix sources file with a top-level "hold" (the reason) keeps its pin:
# use it when a new upstream build needs packaging work first.
held() {
  if jq -e 'has("hold")' "$1" >/dev/null; then
    echo "$1 held at $(jq -r .phoenix.version "$1"), upstream has $2: $(jq -r .hold "$1")" >&2
    return 0
  fi
  return 1
}

changed=false
if held sources.json "$linux_build"; then
  :
elif [ "$new_linux" != "$(jq . sources.json)" ]; then
  printf '%s\n' "$new_linux" >sources.json
  echo "phoenix: $linux_build ($linux_phoenix_hash)"
  changed=true
fi

if held sources-linux-aarch64.json "$linux_arm_build"; then
  :
elif [ "$new_linux_arm" != "$(jq . sources-linux-aarch64.json)" ]; then
  printf '%s\n' "$new_linux_arm" >sources-linux-aarch64.json
  echo "linux arm64 phoenix: $linux_arm_build ($linux_arm_phoenix_hash)"
  changed=true
fi

if held sources-darwin.json "$darwin_build"; then
  :
elif [ "$new_darwin" != "$(jq . sources-darwin.json)" ]; then
  printf '%s\n' "$new_darwin" >sources-darwin.json
  echo "darwin phoenix: $darwin_build ($darwin_phoenix_hash)"
  changed=true
fi

if [ "$new_loader" != "$(jq . sources-loader.json)" ]; then
  printf '%s\n' "$new_loader" >sources-loader.json
  echo "loader: $loader_ver ($(jq -r '"\(.owner)/\(.repo)@\(.rev[0:7]), \(.hash)"' sources-loader.json))"
  changed=true
fi

if [ "$new_toggler" != "$(jq . sources-toggler.json)" ]; then
  printf '%s\n' "$new_toggler" >sources-toggler.json
  echo "toggler: $toggler_ver ($toggler_hash)"
  changed=true
fi

if [ "$changed" = false ]; then
  echo unchanged
  exit 0
fi
