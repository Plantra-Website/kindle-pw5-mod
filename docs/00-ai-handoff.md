# 00 — AI / contributor handoff (start here)

**In plain English:** Start here for the canonical snapshot of the modded Kindle: what is implemented, how the system is laid out, what to avoid breaking, and where each topic is documented. It keeps exact offsets/commands in clearly marked reference sections.

**Risk:** low — orientation and reference only; follow linked topic/recovery docs before changing the device.

## In this document
- **0.1** The short version — plain-language state of the device
- **0.2** For AI agents / maintainers — read order, invariants and quick links
- **0.3** Device facts (reference) — model, storage, chroot layout
- **0.4** Implemented and verified (reference) — what is on the device and where it is documented
- **0.5** Binary patches at a glance (reference) — stock/patched hashes and offsets
- **0.6** Hard-won gotchas (reference) — read before changing anything
- **0.7** Quick verification from SSH (reference) — one-shot status check
- **0.8** Documentation map (reference) — reading path and file index

## 0.1 The short version

This repo is meant to be handed to a person or an AI as a **stepping-off point**:
it records every non-obvious device change, exact offset, verified behavior and
dead end on a jailbroken Kindle PW5 so nobody has to rediscover them. It does
not contain Amazon firmware, the jailbreak, credentials or books.

- **Boot / access:** boots straight into KOReader in ~19–20 s (actual UI shown
  + 1 s settle; last clean boot 19.2 s on 2026-12-28) with no Amazon home or X
  server; root SSH is available early on TCP 22.
- **KOReader UX:** History is Home, Quick settings opens from the top-right
  corner, frontlight uses sysfs, and Exit → Power off/Reboot works.
- **On-demand X / KinAMP:** KinAMP and Chromium run on X only while open,
  then stop X and return to KOReader.
- **Bluetooth audio:** mixer output and Bluetooth PCM are true 2-channel stereo;
  the KinAMP Bluetooth button opens a GTK device picker.
- **Navidrome:** KOReader/KinAMP can browse and stream a Navidrome library over
  Wi-Fi into KinAMP-minimal.
- **Sleep:** Exit → Sleep, auto-suspend and power-button wake work with the
  Amazon framework stopped; Wi-Fi and Bluetooth daemons stay alive.
- **Browser / e-ink:** Chromium 112 runs on the native Y8 display with
  `eink_tune` cleanup; scoped browser/KOReader waveform profiles are wired into
  boot and browser lifecycle with automatic stock fallback.
- **Safety / recovery:** make backups and `sync`; the boot hook keeps stock
  services running until KOReader is ready, falls back to stock UI in the same
  boot if KOReader is missing or fails to start, and uses one-shot
  `/mnt/us/boot-stock` (or persistent `/mnt/us/disable-mods`) for post-start
  exit/crash or manual stock boot. Boot log: `/mnt/us/koreader-boot.log`.
  **Debug-only on this unit:** rootfs stays writable so `mntroot rw` is a no-op;
  normal installs should keep stock read-only rootfs and run `mntroot rw`.
  All patches, backups and restore commands are documented.

## 0.2 For AI agents / maintainers

- **Read order:** this file → the relevant topic doc → that doc's reference
  section. Consult `docs/07-verification.md` before/after changes and
  `docs/14-recovery-and-rollback.md` before editing anything.
- **Invariants:** the device is intentionally framework-less; Bluetooth daemons
  (`btmanagerd`, `acsbtfd`, `wmt_service`, `audiomgrd`) must stay alive; back up
  before rootfs edits, run `mntroot rw` (this unit's persistent-rw rootfs is a
  debug-only convenience — normal installs leave stock read-only), `sync`
  before reboot; verify MD5s before/after patching; never commit secrets or
  firmware binaries.
- **Quick checks:** live commands and expected values are in section 0.7
  ("Quick verification from SSH"); the full checklist is
  `docs/07-verification.md`.
- **If you only read one thing:** read section 0.6 ("Hard-won gotchas") before
  changing anything.

## 0.3 Device facts (reference)

| Fact | Value |
|---|---|
| Model | Kindle Paperwhite 5 (`malbec` / `juno`) |
| Firmware | `5.17.1.0.3` (`Kindle 5.17.1.0.3`) |
| Kernel | `4.9.77-lab126` armv7l |
| Access | Jailbroken root SSH on **TCP 22** (default SSH port) via KOReader's bundled `dropbear` (root password set on device, not in repo) |
| Network | Wi-Fi DHCP address (use `<kindle-ip>` in examples; IP can change); SSH on default TCP port 22 (older revisions used `3344`) |
| KOReader | `v2026.07.1` at `/mnt/us/koreader` (upgraded from `v2024.11-227-g9f61c230a_2025-03-09` on 2026-12-26 per `version.log`; `1-kindle-*`/`2-kindle-*` patches preserved) |
| Rootfs | **Debug-only on this unit:** stays writable (`/dev/root` mounts `rw`) because `/etc/upstart/system.conf` keeps the final remount as `mount -o rw,remount /` instead of stock `ro` (see `docs/01-fast-boot-and-ssh.md` section 1.2.4). Normal installs should leave stock read-only and run `mntroot rw` before editing `/etc`, `/usr`, `/var/local`; `sync` before reboot |
| Storage | `/dev/root` ext3 ~97% full (~16 MB free); `/mnt/us` `fuse.fsp` ~25 GB free; `/var/local` ~70 MB used / ~853 MB free, 8% used (measured 2026-12-27) |
| Browser chroot | `/var/local/browser112` is a mountpoint for a 1 GiB ext4 loop image at `/mnt/us/browser112.img` (mounted lazily by `browser112.sh`/`chrome112.sh` when the browser opens, not at boot), freeing `/var/local` for rootfs-needed files. Chroot image uses ~366 MB / ~562 MB free, 39% used (measured 2026-12-27; main `chrome-profile` kept) |
| `device/` tree | Exact copies of edited files; `device/etc/upstart/koreader.conf` → `/etc/upstart/koreader.conf`; `settings.reader.lua` has `device_id` redacted |

The device is intentionally **framework-less**: no Amazon home/X at boot, early
KOReader, on-demand X only for KinAMP/Chromium, Bluetooth daemons stay alive.
Several patches exist specifically because the Amazon framework and its LIPC
sources are stopped — do not remove them without understanding those effects.

## 0.4 Implemented and verified (reference, as of 2026-12-28)

| Area | What is on the device | Where documented |
|---|---|---|
| Fast boot / splash | `/etc/upstart/splash` stubs suppress the boot splash bar only; `x.conf` is `start on manual_x`; jobman disabled; motd empty; boot-timing optimizations and measured timeline in section 1.5 (early frontlight patch removes powerd LIPC wait; userstore bind + `/var/local/koreader-hot-<git-rev>` libs/common cache; lazy Home/Quick settings/KinAMP; 10 unused stock plugins disabled; appmgrd mesquite reseed skipped behind a firmware-keyed seed marker; early-stop job for heavy non-UI stock children; `bin/lipc-wait-event` shim fixes the early LIPC/EPIPE race) | `docs/01-fast-boot-and-ssh.md`, `device/etc/upstart/*`, `device/mnt/us/koreader/bin/` |
| Early hook / RAM saver / SSH / boot fallback | `/etc/upstart/koreader.conf`: bind mounts from `/mnt/base-us/koreader` + `/var/local/koreader-hot-<git-rev>` for `libs/common` (built by `hot-cache-libs.sh`), background iptables re-check loop with 0.5/1/2/4 s backoff (TCP 22 + UDP 8134), dropbear keep-alive loop, full early-stop list stopped with `--no-wait`; `/etc/upstart/koreader-early-stop.conf` stops late-starting heavy lab126 children (skips stock mode); `/etc/upstart/appmgrd.conf` skips the per-boot mesquite reseed when the firmware-keyed seed marker/key files are healthy; normal mode preflights KOReader files, loads scoped waveform, launches KOReader (`KOREADER_FASTBOOT=1`, `nice -n -20`, `ionice -c 1 -n 0`, `bin/` added to PATH for `lipc-wait-event` shim) under a ready watchdog, and starts the RAM saver only after `/var/tmp/koreader_ready` (actual full-screen UI shown + 1 s); missing files or startup failure time out to `resume_stock_inplace`, which restores the full early-stop list before stock X in the same boot (no reboot); post-ready exit/crash triggers one-shot `/mnt/us/boot-stock` reboot to stock UI; `/mnt/us/disable-mods` persistent stock; optional Jobman hand-off; `bootguard.conf` fallback if hook never runs | `docs/01-fast-boot-and-ssh.md`, `docs/11-memory-and-swap.md`, `docs/14-recovery-and-rollback.md` |
| KOReader UX | History = Home (lazy Home patch; no eager ReaderUI at boot), lazy-loaded Kindle-like Quick settings (with pcall fallback), lazy KinAMP player/backend, early sysfs frontlight, Exit → Power off (FBInk clear) / Reboot patches; 10 unused stock plugins disabled; `auto_suspend_timeout_seconds = 600`, `screensaver_type = "readingprogress"` | `docs/02-koreader-ux.md`, `docs/03-frontlight-poweroff.md`, `device/mnt/us/koreader/patches/`, `device/mnt/us/koreader/plugins/kinamp.koplugin/main.lua` |
| Sleep / auto-suspend | `/usr/bin/powerd` patched at `0x14888` (`mov r0,#1; bx lr`) to skip the `pbisplash` framework check. Manual Exit → Sleep and auto-suspend both work; short power press wakes with frontlight/Wi-Fi/BT intact | `docs/10-sleep-and-powerd.md` |
| Battery / thermal logging + CPU | `/mnt/us/battery-log.sh` + `/etc/upstart/battery-log.conf` log battery/thermal/CPU CSV every 300 s (`/mnt/us/battery-log.csv`); CPU governor benchmark recorded in docs/10 (boot stays `performance` pending unplugged drain test) | `docs/10-sleep-and-powerd.md` section 10.5 |
| Memory / swap | `/dev/zram0` 512 MiB compressed RAM swap (`lzo`), swappiness 60, no disk swap; single owner `/etc/upstart/zram_setup.conf` creates it when absent | `docs/11-memory-and-swap.md` |
| On-demand X / KinAMP | `kinamp.sh` wrapper starts X via `/sbin/start x`, stops it on exit; KinAMP BT button patched to open `bt_menu.sh` picker; BT stack untouched by RAM saver | `docs/04-on-demand-x-and-kinamp.md`, `docs/05-bluetooth-picker.md` |
| Bluetooth stereo | `audiomgrd` `0x5edc` (`mov r2,#2`), `libbluetooth.so` `0xdbfe8` (`num_channel=2`); stock SBC negotiation kept; verified L/R test tones | `docs/06-bluetooth-stereo.md`, `tools/patch_binaries.py` |
| Navidrome | Streaming browser in `kinamp.koplugin` + `navidrome/`; config `/mnt/us/KinAMP/.navidrome.conf` is **not** in repo | `docs/09-navidrome.md` |
| Chromium 112 browser | Ubuntu 18.04 armhf chroot at `/var/local/browser112`; source-built Chromium 112 with Y8 patch; launcher `/mnt/us/browser112/`; KOReader plugin Tools → Web browser; 8-bit Y8 Xorg with Skia `kGray_8`; bottom matchbox keyboard; return to KOReader; `eink_tune.so` LD_PRELOAD via x.conf clears hwtcon `update_flags`, uses A2 for large partial updates, runs periodic partial AUTO cleanup every 24 fast frames and idle/union full-panel GC16 `umode=1` cleanup; `chrome112.sh` suppresses restore-pages bubble; scoped waveform profiles (browser 7-frame zone-7 A2; KOReader 8-frame zone-7 A2 + zero-hold trims; stock fallback) are loaded through `waveform_profile.sh`: boot loads KOReader, browser launch swaps to browser and restores KOReader on exit, and stock modes/fallback load stock; raw `.wbf` cache on `/var/local/waveform-profiles/` preferred for fast reload | `browser112/README.md`, `browser112/chromium-112-kindle-y8.patch`, `browser112/eink_tune.c`, `browser112/make_waveform_profiles.py`, `browser112/waveform_profile.sh`, `docs/12-browser-performance.md`, `docs/13-eink-panel-and-waveform.md` |

## 0.5 Binary patches at a glance (reference)

All stock/patched MD5s are checked by `tools/patch_binaries.py`:

| Path | Stock MD5 | Patched MD5 | Offset / change |
|---|---|---|---|
| `/usr/bin/powerd` | `9d18603a3fd714f4143741e1fdcb522a` | `f9dbdfc482afc5acc9541ed1ec05b2da` | `0x14888`: `90119fe50dc0a0e1` → `0100a0e31eff2fe1` (`mov r0,#1; bx lr`) |
| `/usr/bin/audiomgrd` | `749d1f61e6ec7359b756b9eac5b4740c` | `3255f775a1c65a9b1f9e151a81d1a3b0` | `0x5edc`: `mov r2,#1` → `mov r2,#2` (2-channel) |
| `/usr/lib/libbluetooth.so` | `5607a4b1e0bb44ce22f0bfa17a6d17db` | `54bc2242507b184920c31b714af77e74` | `0xdbfe8`: `0130a0e3` → `0230a0e3` (`num_channel=1` → `2`) |
| `/mnt/us/KinAMP/KinAMP` | `9b5a05bf72a038882a7dfb7cf9fb07bd` | `f4b815242d3765537d020550dd70ffcb` | `0x86a0`: 74-byte Thumb routine → `system("sh .../bt_menu.sh >/dev/null 2>&1 &")` |
| `/var/local/browser112/usr/lib/chromium-browser/chromium-browser` | stock Ubuntu payload backup `/mnt/us/backups/chromium-browser.112.orig` | source-built Chromium 112.0.5615.49 (Y8 patch built in) | `chromium-112-kindle-y8.patch`; old binary patch was offset `0x3ff3c32` (`movs r0,#0` → `movs r0,#12` = `kGray_8`) |

Stock backups on device: `/mnt/us/backups/powerd.orig`,
`/mnt/us/backups/chromium-browser.112.orig`, `/mnt/us/KinAMP/KinAMP.bak-bt`;
Bluetooth stock backups are under `/var/local/koreader-ux-backup/`
(`audiomgrd.orig`, `libbluetooth.so.orig`).

## 0.6 Hard-won gotchas (reference — read before changing anything)

1. **`powerd`'s `pbisplash` check is why Exit → Sleep used to no-op.** It
   queries `com.lab126.kaf frameworkStarted` and `com.lab126.blanket load`.
   With the framework stopped both LIPC sources are missing, so powerd treats
   the boot splash as still on forever and ignores `powerButton`. The
   `bootSplashCleanup` event does **not** fix this. The binary patch at
   `0x14888` is required.
2. **Raw RTC alarm writes are overwritten.** Writing
   `/sys/class/rtc/rtc0/wakealarm` directly does not survive suspend; `powerd`
   reprograms the RTC in `handle_suspend` from its own wake policy. Use
   KOReader's WakeupMgr (autoshutdown) or the `com.lab126.powerd rtcWakeup`
   LIPC property. Power-button wake is verified.
3. **Framework stopped side effects.** Frontlight LIPC no longer reaches the
   LED → early-priority `1-kindle-frontlight-sysfs.lua` writes `/sys/class/backlight/fp9966-bl{0,1}`.
   Don't re-enable the Amazon framework on top of these mods without testing.
4. **Keep Bluetooth daemons out of the RAM saver list.** `btmanagerd`,
   `acsbtfd`, `wmt_service` and `audiomgrd` must stay running. If restarting
   them: stop `acsbtfd`, `btmanagerd`, `audiomgrd`; start `btmanagerd`,
   `acsbtfd`, `audiomgrd`.
5. **Don't race a KOReader restart.** After `killall reader.lua`, wait until
   `initctl status koreader` says `stop/waiting` before `/sbin/start koreader`
   (or just reboot). Starting while the old upstart task is still stopping once
   caused an unexpected reboot during testing.
6. **BusyBox/shell quirks.** No `ps -o`; use `pidof` or `/proc/*`. No `sleep
   0.5`; use `usleep 500000`. Do not run `eips --help` (it can hang).
7. **Swap:** zram is the default. `/mnt/us` (`fuse.fsp`) rejects `swapon`
   with `EINVAL`, but `/mnt/base-us` is VFAT (`/dev/loop/0`) and **does** accept
   a direct swap file on this kernel (`4.9.77`, verified 16 MiB `swapon` rc=0,
   priority -2, below zram -1). Optional disk swap is documented in `docs/11-memory-and-swap.md`
   but not enabled by default (slow flash writes/wear). `/dev/root` and
   `/var/local` have very little free space. Never `swapoff` with Chromium
   running under memory pressure.
8. **Xorg RGB565 is not usable for Chromium on this panel.** The mtk driver/fb
   stride duplicates horizontally; use the stock 8-bit `StaticGray`/Y8 Xorg and
   the Skia `kGray_8` patch. Do not build/launch with a 16-bit visual.
9. **Secrets never go in the repo.** No root password, SSH keys, Wi-Fi config,
   `/mnt/us/KinAMP/.navidrome.conf` or server credentials. Keep
   `ATTRIBUTION.md` + `LICENSES/` with any fork: KinAMP-derived files are
   GPL-3.0, KOReader-derived files are AGPL-3.0, and the Chromium patch is
   BSD-3-Clause; Kindle firmware binaries are not redistributed.
10. **Backup first.** Copy originals to `/mnt/us/backups/` or
    `/var/local/koreader-ux-backup/` and `sync`. Run `mntroot rw` for rootfs
    edits; this unit's persistent-rw rootfs is a debug-only convenience and
    should not be replicated on normal installs.
    KOReader `libs/common` come from `/var/local/koreader-hot-<git-rev>/` when
    present; after editing those dirs (or updating KOReader) rebuild with
    `sh /mnt/us/koreader/hot-cache-libs.sh` (or remove the cache dir) and
    reboot. The hook falls back to `/mnt/us` if the matching cache is absent.
    Because pure-Lua dirs (`frontend ffi plugins resources fonts l10n`) and
    `libs/common` are bind-mounted over `/mnt/us/koreader/...`, an in-app
    KOReader OTA update cannot reliably replace them while mounted: update
    between boots/off-device and reboot afterwards (new git-rev selects a fresh
    `/var/local/koreader-hot-*` cache; old cache dirs can be deleted).
11. **SSH is on default port 22 now.** The firewall's INPUT policy is `DROP`, so
    `koreader.conf` must open the same TCP port it passes to `dropbear -p`
    (currently `22`). Older revisions used `3344`; the archived legacy boot
    trace and investigation log still mention that historical port.
12. **Boot fallback flags:** missing/failed KOReader startup resumes stock X in
    the same boot (logs `resume_stock_inplace`; no reboot) and restores the
    full early-stop job list (`EARLY_STOPPED_JOBS`, kept in sync with
    `koreader-early-stop.conf`). `/mnt/us/boot-stock` is one-shot (removed on
    the stock boot) and is used for post-ready crash/exit or manual stock
    boot; `/mnt/us/disable-mods` is persistent until removed; both are visible
    over USB. Stock mode starts X with stock refresh behavior and keeps SSH
    alive; the UI is white/blank for roughly 1–2 minutes until `KPPMainApp`
    maps. Optional Jobman is deferred to/handed off if installed; it is not
    bundled. See `docs/01-fast-boot-and-ssh.md` section 1.3.1.
13. **Browser video ghosting vs panel cleanup:** active A2 video has inherent
    moving-edge ghosting; idle/union full-panel GC16 `umode=1` clears paused
    frames/tab-bar residue, but periodic full-panel GC16 during active video is
    rejected. See `docs/12-browser-performance.md` and
    `docs/13-eink-panel-and-waveform.md`.
14. **Do not stop/restart `stored` (Mesquite) prematurely.** `stored` starts on
    `framework_ready` and has a 5-restart limit that triggers a reboot. Starting
    it from `koreader.sh` cleanup before X/framework are ready can crash-loop
    and reboot the device, so `koreader.sh` leaves `stored` out of
    `TOGGLED_SERVICES` and lets the stock boot chain manage it.

## 0.7 Quick verification from SSH (reference)

Preferred one-command check (read-only; checks MD5s, boot/fallback flags, rootfs,
zram, daemons, display/waveform state and profiles):

```sh
KINDLE_HOST=root@<kindle-ip> tools/verify-device.sh
```

Manual spot-check commands:

```sh
IP=<kindle-ip>   # replace with your Kindle's DHCP address
ssh -p 22 root@$IP '
  date; cat /proc/uptime
  echo reader=$(pidof reader.lua)
  echo bpp=$(cat /sys/class/graphics/fb0/bits_per_pixel)
  powerd_test -s | head -8
  cat /proc/swaps; free -m
  md5sum /usr/bin/powerd /usr/bin/audiomgrd /usr/lib/libbluetooth.so /mnt/us/KinAMP/KinAMP
  grep -nE "auto_suspend|autoshutdown" /mnt/us/koreader/settings.reader.lua
  pidof btmanagerd acsbtfd wmt_service audiomgrd
'
```

Expected: `reader.lua` running; `bpp=8`; `powerd_test` state `Active` (or
`Screen Saver`/suspended when idle); `/dev/zram0` 524284 kB swap; patched MD5s
matching the table above; settings `auto_suspend_timeout_seconds = 600`,
`autoshutdown_timeout_seconds = 259200`; all four Bluetooth daemons present.
For a reproducible deploy, run `tools/apply-device.sh --dry-run root@<kindle-ip>`
first, then `tools/apply-device.sh root@<kindle-ip>`; it backs up overwritten
files and MD5-checks before/after upload.

## 0.8 Documentation map (reference)

**Reading path:** System (`docs/01-fast-boot-and-ssh.md`,
`docs/10-sleep-and-powerd.md`, `docs/11-memory-and-swap.md`) → UI
(`docs/02-koreader-ux.md`, `docs/03-frontlight-poweroff.md`) → KinAMP/audio
(`docs/04-on-demand-x-and-kinamp.md`, `docs/05-bluetooth-picker.md`,
`docs/06-bluetooth-stereo.md`, `docs/09-navidrome.md`) → browser/e-ink
(`docs/12-browser-performance.md`, `docs/13-eink-panel-and-waveform.md`) →
verification/recovery/history (`docs/07-verification.md`,
`docs/14-recovery-and-rollback.md`, `docs/08-investigation-log.md`). Jargon
definitions are in `docs/glossary.md`.

- `docs/00-ai-handoff.md` — this file
- `docs/01-fast-boot-and-ssh.md` — boot chain, early hook, zram hook, SSH/motd
- `docs/02-koreader-ux.md` — Home/History, Quick settings, settings/gestures
- `docs/03-frontlight-poweroff.md` — sysfs frontlight, Exit poweroff/reboot
- `docs/04-on-demand-x-and-kinamp.md` — manual X, kinamp.sh wrapper, KinAMP patch
- `docs/05-bluetooth-picker.md` — GTK picker details + device switching
- `docs/06-bluetooth-stereo.md` — stereo root cause, offsets, test tones, headset behavior
- `docs/07-verification.md` — device verification checklist
- `docs/08-investigation-log.md` — historical dead ends and lessons
- `docs/09-navidrome.md` — Navidrome streaming in KinAMP
- `docs/10-sleep-and-powerd.md` — powerd pbisplash fix + suspend/resume
- `docs/11-memory-and-swap.md` — zram swap, resizing, Chromium memory flags
- `docs/12-browser-performance.md` — Chromium browser/video performance, cleanup policy and integration next steps
- `docs/13-eink-panel-and-waveform.md` — panel timing, hwtcon probes, waveform format/stress/profiles
- `docs/14-recovery-and-rollback.md` — files changed, backups, restore/rollback commands
- `docs/glossary.md` — one-line jargon definitions
- `docs/legacy_boot_timeline_sample.txt` — one old boot trace kept for reference
- `README.md` — project overview, repo map, patch recipes
- `LICENSE` — GNU GPL v3.0-or-later for this repo's original content
- `ATTRIBUTION.md` + `LICENSES/` — KinAMP (GPL-3.0), KOReader (AGPL-3.0),
  Chromium (BSD-3-Clause), Amazon firmware exclusion and runtime components
- `browser112/README.md` — Chromium 112 Y8 browser details
- `tools/patch_binaries.py` — reproducible offline binary patcher with MD5 checks (`--verify` / `--dry-run` modes)
- `tools/verify-device.sh` — one-command read-only device health/MD5/profile check over SSH
- `tools/apply-device.sh` — one-command deploy of `device/` files + binary patches with backups and MD5 checks
