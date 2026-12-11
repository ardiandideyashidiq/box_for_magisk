#### Changelog v2.0.1 - 11-12-26
- feat: clash-only mihomo build restored (offline per-arch installer bundles mihomo, dashboard and GeoIP/GeoSite)
- feat: kernel pinned to mihomo v1.19.34 for offline builds
- fix: webroot dashboard redirect and download retry hardening

#### Changelog v2.0.0 - 11-12-26
- BREAKING: clash-only - sing-box/xray/v2fly/hysteria removed
- BREAKING: settings.ini clean break (bin_name/bin_list/xclash_option removed); installer deletes old core data on update
- feat: kernel switched from mihomo to meow-rs (Rust, mihomo-compatible; static musl builds, sha256-verified downloads)
- feat: offline per-arch zips bundle meow (18-21 MB) with built-in dashboard at :9090/ui
- fix: GeoSite loads from geosite.dat (renamed from GeoSite.dat on update); GeoIP from Country.mmdb only

#### Changelog v1.11.0 - 11-12-26
- feat: offline per-arch builds (arm64/armv7/x86_64) with prebuilt cores, yq, curl, dashboard and GeoIP/GeoSite
- fix: installer skips download prompts when binaries are bundled
- ci: build-only offline-build workflow for verifying per-arch zips

#### Changelog v1.10.2 - 05-09-25
- fix(scripts): use `/system/bin/sh` and add `curl` timeout options in box.tool
- fix: escape special characters in restore_ini sed replacement
- box.tool(subs): extend protocol detection & clarify error log
- feat: support Base64 subscription(clash/momo) file in box.tool
- refactor(settings): move GID list to separate gid.list.cfg
- Add restore and apply settings.ini functionality
- box: switch sing-box to single config file

#### Changelog v1.10.1 - 23-08-25
- fix: Improve SSID retrieval accuracy during network switching (network control)