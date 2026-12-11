#!/bin/sh
# Fetch pinned prebuilt clash (mihomo) + helpers for one architecture into
# box/, mirroring exactly where box/scripts/box.tool installs downloads
# on-device:
#   box/bin/{yq,curl,xclash/mihomo}
#   box/clash/dashboard/      (zashboard, via box.tool upxui)
#   box/clash/{Country.mmdb,GeoIP.dat,GeoSite.dat}   (via box.tool geox)
# Also writes box/bin/.offline (arch + versions + sha256 of each binary);
# customize.sh uses it to recognise an offline build and skip all
# download prompts. Fetched files are .gitignored: never commit them,
# the release workflow fetches them at build time.
#
# Usage: offline/fetch-binaries.sh <arm64|armv7|x86_64>
# Env:   SKIP_DASHBOARD=1 / SKIP_GEO=1 for smaller dev builds.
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
  arm64)
    mihomo_asset="mihomo-android-arm64-v8-${MIHOMO_VERSION}"
    yq_arch=arm64; curl_arch=aarch64
    ;;
  armv7)
    mihomo_asset="mihomo-linux-armv7-${MIHOMO_VERSION}"
    yq_arch=arm; curl_arch=armv7
    ;;
  x86_64)
    mihomo_asset="mihomo-linux-amd64-${MIHOMO_VERSION}"
    yq_arch=amd64; curl_arch=x86_64
    ;;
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
rm -f "$BIN/yq" "$BIN/curl" "$BIN/xclash/mihomo"
rm -rf "$ROOT/box/clash/dashboard"
rm -f "$ROOT/box/clash/Country.mmdb" "$ROOT/box/clash/GeoIP.dat" \
      "$ROOT/box/clash/GeoSite.dat"
mkdir -p "$BIN/xclash"
: > "$MANIFEST"
printf 'arch\t%s\n' "$ARCH" >> "$MANIFEST"

# mihomo (clash) -> box/bin/xclash/mihomo (box.service creates bin/clash symlink)
download "https://github.com/MetaCubeX/mihomo/releases/download/${MIHOMO_VERSION}/${mihomo_asset}.gz" "$TMP/mihomo.gz"
gunzip -c "$TMP/mihomo.gz" > "$BIN/xclash/mihomo"
record mihomo "$MIHOMO_VERSION" "$BIN/xclash/mihomo"

# yq (rolling prerelease upstream in box.tool upyq) + static curl (upcurl).
# taamarin/yq publishes no amd64 asset, so x86_64 uses pinned mikefarah/yq.
if [ "$ARCH" = x86_64 ]; then
  download "https://github.com/mikefarah/yq/releases/download/${YQ_X86_64_VERSION}/yq_linux_amd64" "$BIN/yq"
  record yq "${YQ_X86_64_VERSION}-mikefarah-linux_amd64" "$BIN/yq"
else
  download "https://github.com/taamarin/yq/releases/download/prerelease/yq_android_${yq_arch}" "$BIN/yq"
  record yq "prerelease" "$BIN/yq"
fi

download "https://github.com/stunnel/static-curl/releases/download/${CURL_VERSION}/curl-linux-${curl_arch}-glibc-${CURL_VERSION}.tar.xz" "$TMP/curl.tar.xz"
tar -xJf "$TMP/curl.tar.xz" -C "$TMP"
cp "$(find "$TMP" -name curl -type f | head -n 1)" "$BIN/curl"
record curl "$CURL_VERSION" "$BIN/curl"

if [ "${SKIP_GEO:-0}" != 1 ]; then
  geo_base="https://github.com/MetaCubeX/meta-rules-dat/raw/release"
  download "$geo_base/country-lite.mmdb" "$ROOT/box/clash/Country.mmdb"
  download "$geo_base/geoip-lite.dat" "$ROOT/box/clash/GeoIP.dat"
  download "$geo_base/geosite.dat" "$ROOT/box/clash/GeoSite.dat"
fi

if [ "${SKIP_DASHBOARD:-0}" != 1 ]; then
  download "https://github.com/Zephyruso/zashboard/archive/gh-pages.zip" "$TMP/zashboard.zip"
  unzip -q "$TMP/zashboard.zip" -d "$TMP/zashboard"
  mkdir -p "$ROOT/box/clash/dashboard"
  cp -a "$TMP/zashboard/zashboard-gh-pages/." "$ROOT/box/clash/dashboard/"
fi

chmod 0755 "$BIN/yq" "$BIN/curl" "$BIN/xclash/mihomo"

echo "offline binaries for $ARCH ready:"
du -sh "$BIN" "$ROOT/box/clash/dashboard" 2>/dev/null || true
cat "$MANIFEST"
