# 00 — AI / contributor handoff (start here)

This repo is meant to be handed to a person or an AI as a **stepping-off point**:
it records every non-obvious device change, exact offset, verified behavior and
dead end on a jailbroken Kindle PW5 so nobody has to rediscover them. It does
not contain Amazon firmware, the jailbreak, credentials or books.

## Device facts

| Fact | Value |
|---|---|
| Model | Kindle Paperwhite 5 (`malbec` / `juno`) |
| Firmware | `5.17.1.0.3` (`Kindle 5.17.1.0.3`) |
| Kernel | `4.9.77-lab126` armv7l |
| Access | Jailbroken root SSH on **TCP 22** (default SSH port) via KOReader's bundled `dropbear` (root password set on device, not in repo) |
| Network | Wi-Fi DHCP address (use `<kindle-ip>` in examples; IP can change); SSH on default TCP port 22 (older revisions used `3344`) |
| KOReader | `v2026.07.1` at `/mnt/us/koreader` (upgraded from `v2024.11-227-g9f61c230a_2025-03-09` on 2026-12-26 per `version.log`; `2-kindle-*` patches preserved) |
| Rootfs | Read-only by default; run `mntroot rw` before editing `/etc`, `/usr`, `/var/local`; `sync` before reboot |
| Storage | `/dev/root` ext3 ~97% full (~16 MB free); `/mnt/us` `fuse.fsp` ~25 GB free; `/var/local` kept mostly free (~70 MB used / ~853 MB free after moving browser chroot) |
| Browser chroot | `/var/local/browser112` is a mountpoint for a 1 GiB ext4 loop image at `/mnt/us/browser112.img` (mounted at boot by `koreader.conf`), freeing `/var/local` for rootfs-needed files. After removing apt caches, the leftover `.deb` and old test profiles it uses ~208 MB used / 720 MB free (main `chrome-profile` kept) |
| `device/` tree | Exact copies of edited files; `device/etc/upstart/koreader.conf` → `/etc/upstart/koreader.conf`; `settings.reader.lua` has `device_id` redacted |

The device is intentionally **framework-less**: no Amazon home/X at boot, early
KOReader, on-demand X only for KinAMP/Chromium, Bluetooth daemons stay alive.
Several patches exist specifically because the Amazon framework and its LIPC
sources are stopped — do not remove them without understanding those effects.

## Implemented and verified (as of 2026-12-27)

| Area | What is on the device | Where documented |
|---|---|---|
| Fast boot / splash | `/etc/upstart/splash` stubs suppress the boot splash bar only; `x.conf` is `start on manual_x`; jobman disabled; motd empty | `docs/01`, `device/etc/upstart/*` |
| Early hook / RAM saver / SSH | `/etc/upstart/koreader.conf`: 512 MiB zram swap, iptables 22, dropbear keep-alive loop, framework/bloat stop loop (keeps Bluetooth daemons), runs `koreader.sh` | `docs/01`, `docs/11` |
| KOReader UX | History = Home, Kindle-like Quick settings, sysfs frontlight, Exit → Power off (FBInk clear) / Reboot patches; `auto_suspend_timeout_seconds = 600`, `screensaver_type = "readingprogress"` | `docs/02`, `docs/03`, `device/mnt/us/koreader/patches/` |
| Sleep / auto-suspend | `/usr/bin/powerd` patched at `0x14888` (`mov r0,#1; bx lr`) to skip the `pbisplash` framework check. Manual Exit → Sleep and auto-suspend both work; short power press wakes with frontlight/Wi-Fi/BT intact | `docs/10` |
| Memory / swap | `/dev/zram0` 512 MiB compressed RAM swap (`lzo`), swappiness 60, no disk swap; created by the early hook before KOReader | `docs/11` |
| On-demand X / KinAMP | `kinamp.sh` wrapper starts X via `/sbin/start x`, stops it on exit; KinAMP BT button patched to open `bt_menu.sh` picker; BT stack untouched by RAM saver | `docs/04`, `docs/05` |
| Bluetooth stereo | `audiomgrd` `0x5edc` (`mov r2,#2`), `libbluetooth.so` `0xdbfe8` (`num_channel=2`); stock SBC negotiation kept; verified L/R test tones | `docs/06`, `tools/patch_binaries.py` |
| Navidrome | Streaming browser in `kinamp.koplugin` + `navidrome/`; config `/mnt/us/KinAMP/.navidrome.conf` is **not** in repo | `docs/09` |
| Chromium 112 browser | Ubuntu 18.04 armhf chroot at `/var/local/browser112`; source-built Chromium 112 with Y8 patch; launcher `/mnt/us/browser112/`; KOReader plugin Tools → Web browser; 8-bit Y8 Xorg with Skia `kGray_8`; bottom matchbox keyboard; return to KOReader; `eink_tune.so` LD_PRELOAD via x.conf clears hwtcon `update_flags`, uses A2 for large partial updates, runs periodic partial AUTO cleanup every 24 fast frames and idle/union full-panel GC16 `umode=1` cleanup; `chrome112.sh` suppresses restore-pages bubble; scoped waveform profiles (browser 7-frame zone-7 A2; KOReader 8-frame zone-7 A2 + zero-hold trims; stock fallback) generated under `/mnt/us/browser112/`, production still stock until browser/boot lifecycle wiring | `browser112/README.md`, `browser112/chromium-112-kindle-y8.patch`, `browser112/eink_tune.c`, `browser112/make_waveform_profiles.py`, `docs/12-browser-performance.md` |

## Binary patches at a glance

All stock/patched MD5s are checked by `tools/patch_binaries.py`:

| Path | Stock MD5 | Patched MD5 | Offset / change |
|---|---|---|---|
| `/usr/bin/powerd` | `9d18603a3fd714f4143741e1fdcb522a` | `f9dbdfc482afc5acc9541ed1ec05b2da` | `0x14888`: `90119fe50dc0a0e1` → `0100a0e31eff2fe1` (`mov r0,#1; bx lr`) |
| `/usr/bin/audiomgrd` | `749d1f61e6ec7359b756b9eac5b4740c` | `3255f775a1c65a9b1f9e151a81d1a3b0` | `0x5edc`: `mov r2,#1` → `mov r2,#2` (2-channel) |
| `/usr/lib/libbluetooth.so` | `5607a4b1e0bb44ce22f0bfa17a6d17db` | `54bc2242507b184920c31b714af77e74` | `0xdbfe8`: `0130a0e3` → `0230a0e3` (`num_channel=1` → `2`) |
| `/mnt/us/KinAMP/KinAMP` | `9b5a05bf72a038882a7dfb7cf9fb07bd` | `f4b815242d3765537d020550dd70ffcb` | `0x86a0`: 74-byte Thumb routine → `system("sh .../bt_menu.sh >/dev/null 2>&1 &")` |
| `/var/local/browser112/usr/lib/chromium-browser/chromium-browser` | stock Ubuntu payload backup `/mnt/us/backups/chromium-browser.112.orig` | source-built Chromium 112.0.5615.49 (Y8 patch built in) | `chromium-112-kindle-y8.patch`; old binary patch was offset `0x3ff3c32` (`movs r0,#0` → `movs r0,#12` = `kGray_8`) |

Stock backups on device: `/mnt/us/backups/powerd.orig`,
`/mnt/us/backups/chromium-browser.112.orig`; Bluetooth backups
`/mnt/us/audiomgrd.orig`, `/mnt/us/libbluetooth.so.orig`,
`/mnt/us/KinAMP/KinAMP.bak-bt`, and `/var/local/koreader-ux-backup/`.

## Hard-won gotchas (read before changing anything)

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
   LED → `2-kindle-frontlight-sysfs.lua` writes `/sys/class/backlight/fp9966-bl{0,1}`.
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
   priority -2, below zram -1). Optional disk swap is documented in `docs/11`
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
10. **Backup first.** Rootfs changes need `mntroot rw`; copy originals to
    `/mnt/us/backups/` or `/var/local/koreader-ux-backup/` and `sync`.
11. **SSH is on default port 22 now.** The firewall's INPUT policy is `DROP`, so
    `koreader.conf` must open the same TCP port it passes to `dropbear -p`
    (currently `22`). Older revisions used `3344`; the archived legacy boot
    trace and investigation log still mention that historical port.

## Chromium 112 source-build notes (built, installed and verified)

The clean armv7 source build (`112.0.5615.49`) completed and is installed in the
browser chroot; the old Ubuntu 18.04 Chromium payload is kept only as a backup
on the device/Mac. Key build settings used:

- armv7 hard-float, `-mfpu=neon-vfpv4 -mthumb -mtune=cortex-a53`, clang-16/lld
- bionic glibc 2.27 sysroot, `host_cpu="arm"`
- `dcheck_always_on=false`, `enable_expensive_dchecks=false`
- `use_dawn=false`, `enable_swiftshader=false`, `enable_vulkan=false`,
  `enable_remoting=false`, `use_qt=false`, `rtc_use_pipewire=false`
- no LTO, symbol level 0
- source patch: `browser112/chromium-112-kindle-y8.patch`

**Strip the final executable.** With `symbol_level=0` + `is_official_build=false`,
the linked `chrome` is still unstripped: the build produced 269,210,820 bytes
because `.symtab`/`.strtab` held ~131 MB of symbols (text+data itself is only
~138 MB). `strip --strip-all chrome` brings it to 138,068,716 bytes — smaller
than the patched Ubuntu 112 binary (146,004,504 bytes). The stripped artifact is
at `out/armhf/chrome.stripped` on the build server; deploy that one.

**Status (2026-12-27): built, installed and verified on the Kindle.** The
stripped `chrome` (renamed `chromium-browser`) plus `resources.pak`,
`chrome_*_percent.pak`, `icudtl.dat`, `snapshot_blob.bin`,
`v8_context_snapshot.bin`, `locales/en-US.pak`, `MEIPreload` and
`chrome_crashpad_handler` were installed into
`/var/local/browser112/usr/lib/chromium-browser/`. Verified:
`ldd` has no missing libs; `--version` = `Chromium 112.0.5615.49`; headless
`--dump-dom` rendered HTML; full Y8 X session via `browser112.sh` rendered
Google with the bottom matchbox keyboard (screenshot checked). The chroot
image uses ~361 MB / 566 MB free after install. Old Ubuntu Chromium package
payload backup: `/tmp/kindle-old-chromium112/` on the Mac and
`/mnt/us/backups/chromium-browser.112.orig` on the Kindle.

## Quick verification from SSH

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

## Documentation map

- `docs/00-ai-handoff.md` — this file
- `docs/01-fast-boot-and-ssh.md` — boot chain, early hook, zram hook, SSH/motd
- `docs/02-koreader-ux.md` — Home/History, Quick settings, settings/gestures
- `docs/03-frontlight-poweroff.md` — sysfs frontlight, Exit poweroff/reboot
- `docs/04-on-demand-x-and-kinamp.md` — manual X, kinamp.sh wrapper, KinAMP patch
- `docs/05-bluetooth-picker.md` — GTK picker details
- `docs/06-bluetooth-stereo.md` — stereo root cause, offsets, test tones
- `docs/07-verification-and-recovery.md` — checklist, backups, rollback
- `docs/08-investigation-log.md` — dead ends and lessons
- `docs/09-navidrome.md` — Navidrome streaming in KinAMP
- `docs/10-sleep-and-powerd.md` — powerd pbisplash fix + suspend/resume
- `docs/11-memory-and-swap.md` — zram swap, resizing, Chromium memory flags
- `docs/12-browser-performance.md` — current browser/video performance, cleanup policy, artifact findings, waveform profiles and integration next steps
- `README.md` — summary table, repo map, patch recipes
- `LICENSE` — GNU GPL v3.0-or-later for this repo's original content
- `ATTRIBUTION.md` + `LICENSES/` — KinAMP (GPL-3.0), KOReader (AGPL-3.0),
  Chromium (BSD-3-Clause), Amazon firmware exclusion and runtime components
- `browser112/README.md` — Chromium 112 Y8 browser details
- `tools/patch_binaries.py` — reproducible offline binary patcher with MD5 checks
