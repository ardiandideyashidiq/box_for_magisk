#!/bin/sh
# Fetch pinned prebuilt meow (clash) + helpers for one architecture into
# box/, mirroring exactly where box/scripts/box.tool installs downloads
# on-device:
#   box/bin/{yq,curl,xclash/meow}
#   box/clash/{Country.mmdb,geosite.mrs}   (via box.tool geox)
# The dashboard is meow's built-in UI at :9090/ui, so no dashboard payload
# is bundled. Also writes box/bin/.offline (arch + versions + sha256 of
# each binary); customize.sh uses it to recognise an offline build and
# skip all download prompts. Fetched files are .gitignored: never commit
# them, the release workflow fetches them at build time.
#
# Usage: offline/fetch-binaries.sh <arm64|armv7|x86_64>
# Env:   SKIP_GEO=1 for smaller dev builds.
set -eu

ARCH=${1:?usage: fetch-binaries.sh <arm64|armv7|x86_64>}
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
# shellcheck disable=SC1091
. "$ROOT/offline/versions.env"

BIN="$ROOT/box/bin"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT INT TERM
MANIFEST="$BIN/.offline"

case "$ARCH" in
  arm64)  asset_arch="aarch64-unknown-linux-musl"; yq_arch=arm64; curl_arch=aarch64 ;;
  armv7)  asset_arch="armv7-unknown-linux-musleabihf"; yq_arch=arm; curl_arch=armv7 ;;
  x86_64) asset_arch="x86_64-unknown-linux-musl"; yq_arch=amd64; curl_arch=x86_64 ;;
  *)
    echo "unsupported arch: $ARCH (want arm64|armv7|x86_64)" >&2
    exit 1
    ;;
esac

download() {
  url=$1; dest=$2
  echo "== $url"
  curl -fSL --retry 8 --retry-delay 10 --retry-all-errors -o "$dest" "$url"
}

record() {
  name=$1; version=$2; file=$3
  hash=$(sha256sum "$file" | awk '{print $1}')
  printf '%s\t%s\t%s\n' "$name" "$version" "$hash" >> "$MANIFEST"
}

# Clean previously fetched artifacts so archs never mix in one build.
rm -f "$BIN/yq" "$BIN/curl" "$BIN/xclash/meow" "$BIN/xclash/LICENSE-meow"
rm -f "$ROOT/box/clash/Country.mmdb" "$ROOT/box/clash/geosite.mrs"
mkdir -p "$BIN/xclash"
: > "$MANIFEST"
printf 'arch\t%s\n' "$ARCH" >> "$MANIFEST"

# meow (clash) -> box/bin/xclash/meow (box.service creates bin/clash symlink).
# Upstream ships no Android-target assets; the static linux-musl builds run
# on Android. Verify against the published .sha256.
meow_asset="meow-${MEOW_VERSION}-${asset_arch}.tar.gz"
meow_url="https://github.com/meow-rs/meow-rs/releases/download/${MEOW_VERSION}/${meow_asset}"
download "$meow_url" "$TMP/$meow_asset"
download "${meow_url}.sha256" "$TMP/${meow_asset}.sha256"
( cd "$TMP" && sha256sum -c "${meow_asset}.sha256" >/dev/null )
tar -xzf "$TMP/$meow_asset" -C "$TMP"
cp "$(find "$TMP" -name meow -type f | head -n 1)" "$BIN/xclash/meow"
record meow "$MEOW_VERSION" "$BIN/xclash/meow"
download "https://raw.githubusercontent.com/meow-rs/meow-rs/main/LICENSE" "$BIN/xclash/LICENSE-meow"

# yq (rolling prerelease upstream in box.tool upyq) + static curl (upcurl).
# taamarin/yq publishes no amd64 asset, so x86_64 uses pinned mikefarah/yq.
if [ "$ARCH" = x86_64 ]; then
  download "https://github.com/mikefarah/yq/releases/download/${YQ_X86_64_VERSION}/yq_linux_amd64" "$BIN/yq"
  record yq "${YQ_X86_64_VERSION}-mikefarah-linux_amd64" "$BIN/yq"
else
  download "https://github.com/taamarin/yq/releases/download/prerelease/yq_android_${yq_arch}" "$BIN/yq"
  record yq "prerelease" "$BIN/yq"
fi

curl_asset="curl-linux-${curl_arch}-glibc-${CURL_VERSION}.tar.xz"
download "https://github.com/stunnel/static-curl/releases/download/${CURL_VERSION}/${curl_asset}" "$TMP/curl.tar.xz"
tar -xJf "$TMP/curl.tar.xz" -C "$TMP"
cp "$(find "$TMP" -name curl -type f | head -n 1)" "$BIN/curl"
record curl "$CURL_VERSION" "$BIN/curl"

if [ "${SKIP_GEO:-0}" != 1 ]; then
  download "https://github.com/MetaCubeX/meta-rules-dat/raw/release/country-lite.mmdb" "$ROOT/box/clash/Country.mmdb"
  # upstream ships geosite.mrs only inside BundleMRS.7z (no single-file asset)
  download "https://github.com/MetaCubeX/meta-rules-dat/releases/latest/download/BundleMRS.7z" "$TMP/BundleMRS.7z"
  if command -v 7z >/dev/null; then
    sevenz=7z
  elif command -v 7za >/dev/null; then
    sevenz=7za
  else
    echo "7z (p7zip) is required to extract geosite.mrs from BundleMRS.7z" >&2
    exit 1
  fi
  mkdir -p "$TMP/mrs"
  "$sevenz" x -y -o"$TMP/mrs" "$TMP/BundleMRS.7z" >/dev/null
  geosite_mrs=$(find "$TMP/mrs" -iname geosite.mrs -type f | head -n 1)
  if [ -z "$geosite_mrs" ]; then
    echo "geosite.mrs not found in BundleMRS.7z, archive contents:" >&2
    find "$TMP/mrs" -type f | head -n 100 >&2
    exit 1
  fi
  cp "$geosite_mrs" "$ROOT/box/clash/geosite.mrs"
fi

chmod 0755 "$BIN/yq" "$BIN/curl" "$BIN/xclash/meow"

echo "offline binaries for $ARCH ready:"
du -sh "$BIN" 2>/dev/null || true
cat "$MANIFEST"
