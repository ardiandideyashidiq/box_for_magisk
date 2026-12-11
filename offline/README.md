# Offline (per-arch) builds

The plain `box_for_root-<version>.zip` release asset is the online
installer: it contains only scripts/config templates, and the proxy
cores are downloaded on-device (`box.tool upkernel` etc.).

Offline assets additionally bundle prebuilt binaries so the module can
be installed with no network:

| Asset | Device arch |
| --- | --- |
| `box_for_root-<version>-arm64.zip` | `arm64-v8a` (most phones) |
| `box_for_root-<version>-armv7.zip` | `armeabi-v7a` |
| `box_for_root-<version>-x86_64.zip` | `x86_64` (emulators) |

Each contains all cores (`mihomo`, `sing-box`, `xray`, `v2fly`,
`hysteria`), `yq`, static `curl`, the zashboard dashboard for
clash/sing-box, and GeoIP/GeoSite data. `customize.sh` detects the
bundled binaries (marker `box/bin/.offline`, generated during fetch)
and skips every download prompt, so install works fully offline —
only the *user's own* subscription/config still needs network at
runtime, as before.

The online zip remains the asset referenced by `update.json`, so
in-manager online updates keep working; offline zips are installed
manually. Online updates (`box.tool upkernel|geox|upxui`) also remain
available after an offline install. Note that updating with an offline
zip replaces the bundled kernels with that zip's pinned versions
(user configs/data under `/data/adb/box` are still backed up and
restored by `customize.sh`).

## Building one locally

```sh
offline/fetch-binaries.sh arm64     # pinned versions: offline/versions.env
./build.sh box_for_root-offline-arm64.zip
git clean -fdx box/bin box/clash box/sing-box box/xray box/v2fly box/hysteria  # drop fetched files again
```

Fetched binaries are `.gitignore`d — never commit them. The release
workflow (`.github/workflows/release.yml`, `offline` input) does the
fetch/build/clean cycle itself. Set `SKIP_DASHBOARD=1` / `SKIP_GEO=1`
for smaller dev builds.
