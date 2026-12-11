# Box for Root (BFR) — agent notes

Magisk/KernelSU/APatch module that runs the clash transparent proxy core (meow-rs, a Rust mihomo-compatible kernel) on rooted Android. **Clash-only since v2.0.0**: sing-box/xray/v2fly/hysteria support was removed and mihomo itself replaced by meow in the same unreleased v2.0.0 (clean-break `settings.ini` — no `bin_name`/`bin_list`/`xclash_option`; the out-of-scope BFR Manager APK still expects the old keys). Almost everything is shell; there is no compiled code, test suite, linter, or formatter in this repo.

## Layout: two trees with different lives

- Repo/module root (`customize.sh`, `module.prop`, `META-INF/`, `sbfr`, `box_service.sh`, `uninstall.sh`, `action.sh`, `webroot/`) is the flashable module. `customize.sh` runs at install with `SKIPUNZIP=1` and extracts manually.
- `box/` in the repo is a *payload template*: on install it is moved to `/data/adb/box/` (persistent across module updates, unlike the module dir `/data/adb/modules/box_for_root`). Templates in `box/*/config.*` are placeholders ("Please enter or replace..."), not working configs.
- The proxy-core binary is **not in the repo**. Meow is downloaded on-device into `/data/adb/box/bin/xclash/meow` (`bin/clash` is a symlink to it; `box.service:xclash()` maintains the link), alongside helpers `yq`/`curl` in `box/bin/`. Upstream ships no Android assets, so the static linux-musl builds are used. `box.tool upkernel|upyq|upcurl` downloads/updates them (sha256-verified for the kernel). Offline zips bundle the same files (see Build).

## Build

```sh
./build.sh        # zip -r -o -X -ll box_for_root-<version from module.prop>.zip, excludes .git, CHANGELOG.md, update.json, build.sh, .github/, docs/
unzip -l box_for_root-*.zip   # sanity-check contents
```

- `./build.sh <name>.zip` accepts an explicit output name (used for per-arch offline zips). Anything not in that exclusion list ships in the zip — including stray root files. Keep this in mind when adding files.
- Offline per-arch builds: `offline/fetch-binaries.sh <arm64|armv7|x86_64>` downloads the pinned meow/helpers in `offline/versions.env` (same upstream assets `box.tool` uses) into `box/bin/` (+ GeoX; dashboard is meow's built-in `/ui`, no payload), writing a `box/bin/.offline` version/SHA-256 manifest. Fetched files are `.gitignore`d — never commit them; `release.yml`'s `offline` input fetches per arch, builds `box_for_root-<version>-<arch>.zip`, then `git clean`s. `customize.sh` detects `.offline` and skips the mirror/download prompts. The plain online zip stays the `update.json` target.
- Version source of truth is `module.prop` (`version=`, `versionCode=`). Don't hand-bump for a release: `.github/workflows/release.yml` (manual `workflow_dispatch` with tag/branch/changelog inputs) rewrites `module.prop`, `update.json` (`versionCode` = `YYYYMMDD`), and `CHANGELOG.md`, force-pushes, runs `./build.sh`, and creates the GitHub release. `debug.yml` on push to `master` rewrites version to `<version>(<short-hash>)` in CI only; a commit message containing `[ci]` additionally builds a prerelease zip + Telegram upload.

## Verification (no tests exist)

Host-side, the most you can do:

```sh
bash -n box/scripts/* box/settings.ini customize.sh sbfr box_service.sh action.sh uninstall.sh
```

**Do not execute the scripts on the host.** They `source /data/adb/box/settings.ini`, assume Android + BusyBox + root + iptables/`getprop`/`getevent`, and mutate configs. Real verification is on-device: install the zip from the Magisk/KSU/APatch manager (recovery install is unsupported; KSU < `10670` is rejected in `customize.sh`), reboot, then e.g. `su -c /data/adb/box/scripts/box.tool check` (runs the selected core's own config test) and read `/data/adb/box/run/*.log`.

## Shell dialect — the big trap

- Shebangs say `/system/bin/sh`, but the scripts use mksh/bash extensions throughout: `[[ ... == @(a|b) ]]`, arrays, `source`, `&>`. Do not POSIX-ify them and do not "fix" them to satisfy a default shellcheck config (none exists here).
- They depend on BusyBox applets (`busybox awk/sed/grep/pkill/pidof/setuidgid/crond/wget`, Magisk/KSU/APatch BusyBox on `PATH`). Prefer `busybox ...` for applets whose GNU/BusyBox behaviour matters; `box.service` warns if BusyBox < 1.36.1.
- Android version checks use `getprop ro.build.version.release`; on Android >= 11 iptables commands get `-w 100`.

## `box/settings.ini` is executable code, not just config

- It is *sourced* by every script in `box/scripts/`. It defines the shared variables (`network_mode`, `tproxy_port=9898`, `redir_port=9797`, `clash_config`, …) and the `log()`/`notify()` helpers everything else calls. Renaming a variable breaks all scripts.
- Sourcing it has side effects: it creates `ap.list.cfg`/`gid.list.cfg`/`package.list.cfg` if missing (and parses them into `ap_list`, `ignore_out_list`, `gid_list`, `packages_list`, `proxy_mode`).
- A syntax error in it is fatal everywhere: each script starts with `/system/bin/sh -n /data/adb/box/settings.ini` and aborts to `/data/adb/box/run/settings_err.log`. Keep values quoted/shell-safe.

## Runtime flow and entry points

- Boot: `box_service.sh` (copied by `customize.sh` to `/data/adb/service.d/`, or `/data/adb/ksu/service.d/` when KSU versionCode < 10683) waits for `init.svc.bootanim=stopped`, then runs `box/scripts/start.sh` → `box.service start`, then `box.iptables enable`, then starts `inotifyd` watchers. `start.sh`'s initial iptables-enable poll checks `pidof clash`.
- Watchers started by `start.sh`: `box.inotify` on the module dir (responds to the manager's `disable` file appearing/vanishing by starting/stopping service+iptables), `net.inotify` on `/data/misc/net` (refreshes anti-loopback rules), `ctr.inotify` on `/data/misc/net/rt_tables` (Wi-Fi/SSID network-state service control, gated by `enable_network_service_control`; it `source`s `ctr.utils`).
- Start/stop order matters and is duplicated in `sbfr`, `action.sh`, and `start.sh`: **start = `box.service start` then `box.iptables enable`; stop = `box.iptables disable` then `box.service stop`**. `box.service restart` uses `iptables disable` + stop, start + `iptables renew`.
- CLI: `/dev/sbfr` (symlink to module's `system/bin/sbfr`, created in `customize.sh`) wraps `start|stop|s <box.service args>|i <box.iptables args>|t <box.tool args>` (the old mihomo `/upgrade*`/`/restart` POST shortcuts were dropped: meow's API has no such endpoints). `action.sh` is the manager action button: toggles based on whether the PID in `/data/adb/box/run/box.pid` is alive.
- Manual mode: if `/data/adb/box/manual` exists, `start.sh` starts only the net watchers and exits — no auto-start, no manager control.
- `box.tool` subcommands: `check|geosub|geox|subs|upkernel|upyq|upcurl|reload|webroot|memcg|cpuset|blkio|bond0|bond1|all` (`subs` is clash-only; `geosub` = `geox`+`subs` then reload if running). `box.service`: `start|stop|restart|status|cron|kcron`. `box.iptables`: `enable|disable|renew`. Run `<script> help` on device for the authoritative list.

## Things that mutate user config at runtime

Expect the service to rewrite files on every start — don't treat on-device configs as read-only templates:

- `box.service:prepare_clash` injects/syncs listeners and ports from `settings.ini` (`tproxy_port` 9898, `redir_port` 9797), adds `external-controller: 0.0.0.0:9090`/`tun:` blocks if absent, strips top-level `tproxy-port`/`external-ui`, appends `sniffer: {enable: false}` when absent (meow's listener ClientHello peek hangs Firefox/Chrome ECH hellos even though sniffing defaults off; verified on device) (meow semantics: use a `listeners:` `type: tproxy, transparent: true, firewall: false, udp: true` entry, injected for tproxy/enhance modes; built-in `/ui` dashboard), sets TUN `include/exclude-package` from `package.list.cfg`, and flips clash `enhanced-mode: fake-ip` → `redir-host` when package/GID/interface filters are configured in non-TUN modes.
- All five `network_mode` values (`redirect|tproxy|mixed|enhance|tun`) are clash-supported; nothing rewrites `network_mode` anymore (the old per-core `sed` coercion died with the other cores). On update, `customize.sh` deletes leftover `/data/adb/box/{sing-box,xray,v2fly,hysteria}` dirs/binaries, `bin/xclash/premium`, the old mihomo binary and zashboard dir, and `GeoIP.dat`; mihomo-era `GeoSite.dat` is renamed to lowercase `geosite.dat` (meow 0.31 parses V2Ray `.dat` directly despite its migration doc saying otherwise).
- `box.service:box_ownership` `chown`s `box_user_group` (`root:net_admin`, or `0:3005`) over `/data/adb/box` and `chmod 6755`s the core binary on each start.
- `box.iptables` has two near-duplicate enable/disable implementations: the `redirect|mixed|tproxy|enhance` branch and the `tun` (else) branch — changes to rule logic usually must be mirrored in both.

## Installer (`customize.sh`) quirks

- Interactive volume-key prompts (`getevent`): download-mirror (ghfast) prompt defaults to *enabled* after 10s no input; per-binary download prompts default to enabled only for `clash`, disabled for others. Per-binary downloads are delegated to `box.tool` (`upyq`/`upcurl`/`all`).
- Update path: existing `/data/adb/box/*` is moved to a temp backup inside `/data/adb/box/`, new payload overlaid, then core configs, missing kernels, `run/`, `ap.list.cfg`, `crontab.cfg`, `package.list.cfg` restored. `settings.ini` restore is **whitelist-only** — the `keys=` list in `restore_ini()`; adding a setting that must survive updates means adding it there too. (`gid.list.cfg` is notably not in the restore list.)
- `webroot/` is excluded from the first unzip and extracted near the end; `webroot/index.html` just redirects to `http://127.0.0.1:9090/ui`. `box.service` calls `box.tool webroot` on KSU (`ksud` present).
- `SKIPUNZIP=1`, `LATESTARTSERVICE=true`, `PROPFILE=true`. `META-INF/.../update-binary` only handles the Magisk path (sources `util_functions.sh`, requires Magisk >= 20.4); KSU/APatch use their own installers running `customize.sh`.
- If no kernel binary exists after install, `customize.sh` rewrites the module description to warn that manual kernel download is required.

## Docs

`README.md` is the summary; full guides are mirrored in `docs/index_{en,id,zh,ru}.md`. Behaviour changes to documented settings/commands should be reflected across the guides, not just the code. Logs/state on device live in `/data/adb/box/run/` (`runs.log`, `<core>.log`, `box.pid`, `settings_err.log`); edit configs only while BFR is stopped.
