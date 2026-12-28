# Kindle PW5 (malbec, FW 5.17.1.0.3) fast-boot + KOReader + KinAMP + stereo Bluetooth

Notes, configs and binary patch recipes from turning a jailbroken Kindle Paperwhite 5
into a fast-booting KOReader device with on-demand X (KinAMP), working Bluetooth
controls and **real stereo** A2DP audio.

The device is already jailbroken and has KOReader installed at `/mnt/us/koreader`.
This repo documents the edits made on top of that base; it does not include the
jailbreak, Amazon firmware, credentials or the user's book library.

**If you are an AI or a new contributor, start with
[`docs/00-ai-handoff.md`](docs/00-ai-handoff.md)** — it is the explicit state
snapshot, exact patch offsets, verified behavior and gotchas list designed to
keep you from re-discovering everything from scratch.

Third-party licenses and provenance (KinAMP GPL-3.0, KOReader AGPL-3.0,
Chromium BSD-3-Clause, Amazon firmware exclusions) are documented in
[`ATTRIBUTION.md`](ATTRIBUTION.md) and [`LICENSES/`](LICENSES/).

## Target device

| | |
|---|---|
| Model | Kindle Paperwhite 5 (`malbec`, `juno`), FW **5.17.1.0.3** |
| Kernel | `4.9.77-lab126 #1 SMP PREEMPT armv7l` |
| Build | `007-juno_17010003_malbec_bellatrix-435190` |
| KOReader | `v2026.07.1` at `/mnt/us/koreader` (upgraded from `v2024.11-227-g9f61c230a_2025-03-09` on 2026-12-26; `2-kindle-*` patches kept) |
| Root | `root:x:0:0:root:/mnt/us/root:/bin/sh` (SSH via KOReader's bundled `dropbear`) |
| Network | Wi-Fi DHCP address (use `<kindle-ip>` in examples); SSH on default TCP port 22; Wi-Fi can be flaky for 20–60 s while X/KinAMP runs |
| Swap | `/dev/zram0` 512 MiB compressed RAM swap (`lzo`, `vm.swappiness=60`); no disk swap by default (optional VFAT swap file on `/mnt/base-us` works on this kernel) — see `docs/11-memory-and-swap.md` |

Rootfs is read-only by default. Run `mntroot rw` before touching `/etc` or `/usr`
and keep backups on `/mnt/us` or `/var/local`.

## What changed (summary)

| Area | Files / offsets | Effect |
|---|---|---|
| Fast boot / splash | `/etc/upstart/splash` (stubs), `koreader.conf`, `koreader.sh` (skip pillow disable LIPC wait), `x.conf` (`start on manual_x`) | Boot straight into KOReader in ~20–21 s, no X, ~223–370 MB `MemAvailable` depending on state |
| Boot chain | `jobman_recovery.conf.disabled`, `system_setup_after_shpm.conf` (`start on started system_setup`) | Remove third-party jobman recovery delay and keep Amazon setup chain running |
| SSH | `koreader.conf` (dropbear on `:22`, iptables), `/etc/motd` emptied | Early root SSH, no login NOTICE/ERROR popup |
| Memory / swap | `koreader.conf`: early `/dev/zram0` reset + `disksize=536870912` + `mkswap`/`swapon`; `browser112/chrome112.sh` memory flags | 512 MiB compressed RAM swap (`lzo`, swappiness 60) ready before KOReader/Chromium; no disk swap (`/mnt/us` is FUSE/FAT-like); see `docs/11-memory-and-swap.md` |
| KOReader UX | `patches/2-kindle-{home,quick-settings,frontlight-sysfs,exit-reboot}.lua`, `settings.reader.lua`, `settings/gestures.lua` | Kindle-like Home, Quick settings shade, sysfs frontlight, poweroff screen blank, tuned e-ink settings |
| KinAMP launch | `/mnt/us/documents/kinamp.sh` wrapper, `x.conf` manual start | X runs only while KinAMP is open; closing KinAMP stops X and restarts KOReader |
| KinAMP Bluetooth picker | `KinAMP` binary patch at `0x86a0`; `bt_menu.lua`, `bt_menu.sh` | Bluetooth button opens GTK device picker instead of hanging on stopped `com.lab126.pillow` |
| Stereo audio (mixer) | `audiomgrd` at `0x5edc` (`mov r2,#1` → `mov r2,#2`) | Mixer output / UIPC stream is 2-channel stereo (48 kHz) |
| Stereo audio (A2DP) | `libbluetooth.so` at `0xdbfe8` (`num_channel=1` → `2`) | Fixes root cause: PCM feeding told the SBC upsampler it was mono; L/R now preserved. Stock SBC negotiation is kept so both WH-CH720N (Stereo) and JBL Charge 5 (Joint Stereo) work |
| Navidrome streaming | `kinamp.koplugin/kinamp_navidrome*.lua`, patched `kinamp_backend.lua`/`kinamp_player.lua`/`main.lua` | Browse/stream albums, playlists, random songs and search from Navidrome over HTTP(S) through KinAMP-minimal; config in `/mnt/us/KinAMP/.navidrome.conf` (not in repo) |
| Sleep / auto-suspend | `/usr/bin/powerd` at `0x14888` (`mov r0,#1; bx lr`), `settings.reader.lua` (`auto_suspend_timeout_seconds = 600`) | powerd's boot-splash/framework-ready check no longer blocks the power button when the Amazon framework is stopped; Exit → Sleep, auto-suspend and power-button wake work |
| Chromium 112 browser | `browser112/` launcher + KOReader plugin; Y8 source patch; `eink_tune.c`; waveform profile generator | Armhf Chromium 112 on the on-demand Y8 X session; refresh cleanup, restore-pages bubble fix, scoped waveform profiles staged — see below and `docs/12-browser-performance.md` / `docs/13-eink-panel-and-waveform.md` |

### Browser / e-ink notes

- Chromium 112 browser path, `eink_tune` cleanup policy, video artifact findings and benchmarks: `docs/12-browser-performance.md`.
- Panel timing, hwtcon probes, waveform format/stress results and scoped profiles: `docs/13-eink-panel-and-waveform.md`.
- Production still uses the stock waveform; browser (7-frame zone-7 A2) and KOReader (8-frame zone-7 A2 + zero-hold trims) profile files are uploaded under `/mnt/us/browser112/`, reload-tested and awaiting lifecycle wiring.

## Repo map

```
README.md                              this file
docs/00-ai-handoff.md                  START HERE for AI/humans: state snapshot, offsets, verified behavior, gotchas
docs/01-fast-boot-and-ssh.md           splash, upstart chain, early KOReader/zram hook, SSH/motd, profile
docs/02-koreader-ux.md                 Home/History, Quick settings, settings/gestures
docs/03-frontlight-poweroff.md         sysfs frontlight patch + Exit poweroff/reboot clear
docs/04-on-demand-x-and-kinamp.md      manual_x, kinamp.sh wrapper, KinAMP binary patch
docs/05-bluetooth-picker.md            bt_menu.lua/sh GTK picker details
docs/06-bluetooth-stereo.md            root cause, offsets, verification, test tones
docs/07-verification.md                device verification checklist
docs/08-investigation-log.md           historical dead ends / lessons learned
docs/09-navidrome.md                   Navidrome/Subsonic streaming browser in the KinAMP plugin
docs/10-sleep-and-powerd.md            powerd pbisplash fix, suspend/resume verification, auto-suspend/RTC notes
docs/11-memory-and-swap.md             zram 512 MiB swap, inspection, resizing, Chromium memory flags, no-disk-swap notes
docs/12-browser-performance.md         browser/video performance, damage/paint path, eink_tune cleanup, browser artifact findings
docs/13-eink-panel-and-waveform.md     panel timing, hwtcon probes, waveform format, stress results, scoped profiles
docs/14-recovery-and-rollback.md       files changed, backup list, restore commands
docs/legacy_boot_timeline_sample.txt   one old boot trace kept for reference

LICENSE                                GNU GPL v3.0-or-later for this repo's original content
ATTRIBUTION.md                         third-party provenance, licenses and redistributed-file notes
LICENSES/                              full GPL-3.0, AGPL-3.0 and Chromium BSD-3-Clause texts
browser112/                            Chromium 112 armhf Y8 browser launcher, KOReader plugin, source patch, eink_tune refresh shim, waveform profile generator
navidrome/                             custom Navidrome modules + modified KinAMP plugin files + UI mock test

device/                                exact copies of edited files pulled from the Kindle
  etc/upstart/                         koreader.conf, x.conf, system_setup_after_shpm.conf, ...
  etc/profile
  mnt/us/koreader/koreader.sh(+bak), patches/, settings.reader.lua, settings/gestures.lua,
                 frontend/ui/elements/{filemanager,reader}_menu_order.lua
  mnt/us/KinAMP/bt_menu.lua, bt_menu.sh, startkinamp.sh
  mnt/us/koreader/plugins/kinamp.koplugin/  modified plugin files for Navidrome
  mnt/us/documents/kinamp.sh
  mnt/us/frontlight.conf
  var/local/koreader-ux-backup/motd.bak

patches/                               KinAMP Thumb snippet source (.S)
tools/patch_binaries.py                reproducible offline binary patcher (verifies md5s)
tools/make_test_tones.py               left-only/right-only 440 Hz stereo WAV generator
tools/verify_bt_stereo.lua             on-device check of libbluetooth PCM/SBC fields
tools/device-debug/                    small LuaJIT /proc/<pid>/mem helpers used during debugging
```

`device/` mirrors the device paths, so a file at `device/etc/upstart/x.conf`
belongs at `/etc/upstart/x.conf`.

## Binary patches at a glance

Run `tools/patch_binaries.py` on stock binaries dumped from the Kindle:

```sh
python3 tools/patch_binaries.py \
  --audiomgrd /path/to/stock/audiomgrd \
  --libbluetooth /path/to/stock/libbluetooth.so \
  --kinamp /path/to/stock/KinAMP \
  --powerd /path/to/stock/powerd \
  --outdir out/
```

| Binary | Stock md5 | Patched md5 | Patch sites |
|---|---|---|---|
| `/usr/bin/audiomgrd` | `749d1f61e6ec7359b756b9eac5b4740c` | `3255f775a1c65a9b1f9e151a81d1a3b0` | `0x5edc`: `0120a0e3` → `0220a0e3` (`mov r2,#1` → `mov r2,#2`) |
| `/usr/lib/libbluetooth.so` | `5607a4b1e0bb44ce22f0bfa17a6d17db` | `54bc2242507b184920c31b714af77e74` | `0xdbfe8`: `0130a0e3` → `0230a0e3` (`num_channel=1` → `2`); stock SBC mode negotiation kept (0xde770 reverted) |
| `/mnt/us/KinAMP/KinAMP` | `9b5a05bf72a038882a7dfb7cf9fb07bd` | `f4b815242d3765537d020550dd70ffcb` | `0x86a0`: 74-byte Thumb routine → `system("sh /mnt/us/KinAMP/bt_menu.sh >/dev/null 2>&1 &")` |
| `/usr/bin/powerd` | `9d18603a3fd714f4143741e1fdcb522a` | `f9dbdfc482afc5acc9541ed1ec05b2da` | `0x14888`: helper → `mov r0,#1; bx lr` (`0100a0e31eff2fe1`), clears `pbisplash` gate when Amazon framework is stopped |

On-device quick recipes (after `mntroot rw`, with backups made):

```sh
# audiomgrd (2-channel mixer output)
printf '\002\040\240\343' | dd of=/usr/bin/audiomgrd bs=1 seek=$((0x5edc)) conv=notrunc

# libbluetooth.so (PCM num_channel=2; leave SBC mode negotiation stock)
printf '\002\060\240\343' | dd of=/usr/lib/libbluetooth.so bs=1 seek=$((0xdbfe8)) conv=notrunc

# powerd (treat boot splash as cleared without the Amazon framework)
printf '\001\000\240\343\036\377\057\341' | dd of=/usr/bin/powerd bs=1 seek=$((0x14888)) conv=notrunc
```

(`printf` octal escapes: `\002\060\240\343` = `02 30 a0 e3`.) For `KinAMP`, use the Python patcher — the embedded string and
Thumb call sequence are easier to get right that way.

## Result / verification snapshot

- **Boot**: `reader.lua` running ~20–21 s after boot, `Xorg` not running, ~223 MB
  `MemAvailable` in the original idle snapshot (~350–370 MB observed later).
- **Swap**: `/proc/swaps` shows `/dev/zram0` 512 MiB (`524284` kB), `lzo`,
  swappiness 60, 0 used at idle; no disk swap configured (but direct VFAT swap
  file on `/mnt/base-us` is supported by this kernel — see `docs/11-memory-and-swap.md`).
- **SSH**: `ssh -p 22 root@<kindle-ip>` works early, no banner noise.
- **KOReader**: Home = History cover grid ("Home / Recently read"), top-right
  corner tap opens Quick settings, sysfs frontlight slider persists to
  `/mnt/us/frontlight.conf`, Exit → Power off blanks the e-ink screen.
- **KinAMP**: Bluetooth button opens picker; closing KinAMP stops X and returns
  to KOReader.
- **Stereo**: with WH-CH720N, left-only test tone plays
  only in the left ear and right-only tone only in the right ear; runtime
  checks show `sampling_freq=48000, num_channel=2, bit_per_sample=16` and SBC
  `channels=2, mode=2 (Stereo)`.
- **Sleep**: with the patched `powerd`, Exit → Sleep (or `powerButton` LIPC)
  goes `Active` → `Screen Saver` → `Ready to suspend` → kernel `mem` suspend;
  a short power-button press wakes to KOReader with frontlight, Wi-Fi and
  Bluetooth daemons intact. Auto-suspend is enabled at 600 s and resets powerd's
  t1 timer every 4 min.
- **Browser**: KOReader Tools → Web browser launches Chromium 112 on the
  on-demand 8-bit Y8 Xorg session with the on-screen keyboard anchored at the
  bottom; closing Chromium stops X and returns to KOReader. The X session
  preloads `/mnt/us/browser112/eink_tune.so`, which resets the hwtcon
  `update_flags` byte left set by KOReader/FBInk, forces A2 on large partial
  refreshes, runs non-flashing partial AUTO cleanup every 24 fast frames, and
  uses a full-panel GC16 `update_mode=1` idle/union cleanup to clear
  paused-frame/tab-bar ghosting. `chrome112.sh` suppresses the “Restore pages?”
  bubble after its SIGKILL exit. Scoped optimized waveform profiles
  (/mnt/us/browser112/400_B158_browser.bin.gz and ..._koreader.bin.gz) are
  generated and reload-tested, with stock fallback; production still uses the
  stock waveform until boot/browser profile switching is wired (see
  `docs/12-browser-performance.md` and `docs/13-eink-panel-and-waveform.md`).

## License

Original content in this repo is licensed under **GNU GPL v3.0 or later**
(`GPL-3.0-or-later`) — see [`LICENSE`](LICENSE). Files derived from third-party
projects remain under their upstream licenses: KinAMP-derived files
(GPL-3.0-or-later), KOReader-derived files (AGPL-3.0), and the Chromium patch
(BSD-3-Clause). See [`ATTRIBUTION.md`](ATTRIBUTION.md) and
[`LICENSES/`](LICENSES/).

## Reuse / fork notes (what is intentionally not in this repo)

This is a public reference/handoff repo, not a backup of one person's Kindle:

- `device/mnt/us/koreader/settings.reader.lua` is a sanitized copy of the
  device's KOReader config (`device_id` redacted). Reading history, library
  files, personal paths and other per-device state stay on the Kindle. If you
  publish your own fork, review it for personal paths, IDs or MAC addresses.
- No credentials are included: root/SSH password, SSH host/user keys, Wi-Fi
  config, `/mnt/us/KinAMP/.navidrome.conf` (Navidrome URL/user/password/token),
  or build-server credentials. SSH examples expect your own key or an
  `SSH_ASKPASS` helper; keep those files out of forks.
- KinAMP Navidrome plugin: the base plugin lives at
  `/mnt/us/koreader/plugins/kinamp.koplugin/` on the device (original backup
  `/var/local/koreader-ux-backup/kinamp.koplugin-orig`); the modified Navidrome
  version is in `navidrome/` and `device/mnt/us/koreader/plugins/kinamp.koplugin/`.
  Its config exists only on the device at `/mnt/us/KinAMP/.navidrome.conf`.
- Stock binary/rootfs backups referenced in `docs/14-recovery-and-rollback.md`
  live on the Kindle (`/mnt/us/backups/`, `/var/local/koreader-ux-backup/`), not
  in git (except tiny text copies). Keep them current before patching, and test
  on a device you can recover.
