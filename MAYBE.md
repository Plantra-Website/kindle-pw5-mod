# Future modding ideas / maybe list

Backlog of things worth looking into next, grouped by effort and payoff. These are
ideas, not verified instructions — check the relevant docs and keep backups
before trying anything on the device.

## 1. Finish what's already staged (highest value, low risk)

- **Scoped waveform profiles (done 2026-12-27):** lifecycle wiring and stock
  fallback are active via `waveform_profile.sh`; see
  `docs/13-eink-panel-and-waveform.md` section 13.3.1. Remaining: visual KOReader
  page-turn and zone 7↔8 drift checks when cooler.
- **Boot hardening / stock fallback (done 2026-12-27):** deferred RAM saver,
  ready watchdog, in-place stock fallback for missing/failed KOReader startup,
  one-shot `/mnt/us/boot-stock`, persistent `/mnt/us/disable-mods`,
  `bootguard.conf` last-resort fallback and optional Jobman handoff; see
  `docs/01-fast-boot-and-ssh.md` section 1.3.1.1 and
  `docs/14-recovery-and-rollback.md`. Remaining: manually exercise the
  interactive Reboot/Power-off shutdown-marker path.
- **Add verification scripts** for the full stack:
  - A single `tools/verify-device.sh` that checks MD5s, boot state, swap,
    daemons, display settings and profiles, instead of pasting commands from
    `docs/00-ai-handoff.md`.
  - Optional `tools/patch_binaries.py --verify` mode or dry-run summary.
- **One-command reproducibility script**
  - Apply `device/` files and binary patches from the repo with backup prompts
    and MD5 checks.
  - Makes forks and recovery much safer, and turns the docs into a repeatable
    build.

## 2. Everyday reading / sleep / power

- **Battery-life study and CPU governor tuning**
  - The docs note the CPU governor is `performance` on both clusters. Measure
    idle drain and reading snappiness with `performance` vs
    `ondemand`/`schedutil`/`powersave`.
  - Add a small battery/thermal logger to `/mnt/us` (voltage/percent, temp
    zones, suspend time).
- **Frontlight quality-of-life**
  - Investigate whether a light sensor/IIO interface exists for auto-brightness.
  - Scheduled warmth/brightness presets (night mode time windows), per-app
    frontlight presets, or a gesture/Quick settings preset.
- **Screensaver / sleep polish**
  - Custom reading-progress screensaver layouts or battery/clock display.
  - Test whether auto-suspend + RTC wake can drive scheduled jobs (nightly
    sync/backup) via WakeupMgr/`rtcWakeup`.
- **Bluetooth page-turn / input**
  - Investigate Bluetooth HID keyboard/remote support: map keys to KOReader
    page turns, brightness, or KinAMP controls.
  - Also useful for typing in the browser without the on-screen keyboard.

## 3. KinAMP / music / Navidrome

- **Better player UX**
  - Queue editing/reordering, shuffle/repeat indicators, sleep timer, volume
    control, track seek, album art, now-playing overlay.
  - Map headset buttons / Bluetooth controls to play-pause/next if the BT stack
    exposes them.
- **Navidrome features**
  - Scrobbling/play-count reporting, star/favorite tracks, offline
    cache/download for Wi-Fi-free playback, playlist editing, podcasts, smarter
    search.
  - Test other Subsonic-compatible servers (Jellyfin, Gonic, Funkwhale etc.)
    since the plugin uses the Subsonic API.
- **Local-library polish**
  - Better metadata/cover handling, folder browsing, gapless playback or
    crossfeed if miniaudio supports it.
  - A simple "resume last queue" across KinAMP restarts.

## 4. Browser / e-ink projects

- **Make the browser feel more native**
  - Solve the DSF=1 UI-scale tradeoff (CSS zoom/UI scaling) for the ~11.85 fps
    gain at full width.
  - Reader-mode bookmarklet, offline start page, download manager UX, clipboard
    support, local web-app launcher.
- **E-ink dashboard / kiosk mode**
  - Boot optionally into a local HTML dashboard (clock, weather, calendar,
    Home Assistant, RSS, Wikipedia/Kiwix).
  - Low-refresh A2 dashboard pages are a great fit for the panel, and this
    could reuse the existing browser launcher.
- **Chromium source/build experiments**
  - Gray8/I420→Y video path or other source-level optimizations already noted
    as deferred.
  - H.264/AAC playback would require a rebuild with proprietary codec flags —
    check licensing first.
- **Background cleanup timer**
  - The docs mention cleanup only runs on the next damage update; a safe
    timer-based cleanup for browser-exit residue could be tested carefully.

## 5. System / reliability / security

- **Boot-time and service audit**
  - Measure a fresh boot timeline further; see which remaining upstart services
    can be trimmed without breaking Bluetooth/audio/sleep.
- **Wi-Fi and SSH resilience**
  - Better Wi-Fi reconnect script, SSH key-only auth or subnet restriction, and
    a small system health page/log.
- **Snapshot and restore**
  - Scripted snapshot of rootfs edits + `/mnt/us` configs before experiments.
  - A documented hardware/USB recovery procedure beyond the existing
    `/mnt/us/disable-mods` and `/mnt/us/boot-stock` flags.
- **Rootfs space and swap tuning**
  - `/dev/root` is very tight (~16 MB); inventory and reclaim if needed, or move
    more mutable state into the loop image/user store.
  - Benchmark zram 512 MiB vs 1 GiB under heavy browser tabs (not just
    swap-off risk).

## 6. Fun / experimental, higher risk

- **Custom X launcher/dashboard** — since X already runs on demand with
  awesome/blanket, a small launcher could offer KinAMP, browser, files,
  settings, or sleep instead of going through KOReader.
- **USB OTG / external keyboard/mouse** — check whether the PW5 USB-C port can
  host HID devices; could turn it into a tiny e-ink terminal.
- **USB mass-storage export of `/mnt/us`** without the Amazon framework, if host
  access is useful for file transfer.
- **E-ink photo frame / wall display** — scheduled wake, refresh a single image,
  suspend; low-power and visually impressive.
- **Alternative lightweight browser** — Chromium 112 works, but a lightweight X
  browser might use less RAM/CPU for simple pages; probably not worth it unless
  Chromium limits are hit.
- **Accessibility / reading tools** — custom fonts, TTS experiments, dictionary
  or translation workflow, large-print UI pack.

## Things to avoid or treat carefully

- Aggressive waveform shortening beyond the tested profiles — DC
  imbalance/retention risk is real; keep stock fallback.
- Removing Bluetooth daemons from the RAM saver without proving stable
  reconnects.
- Re-enabling the Amazon framework on top of the mods without a full regression
  test — powerd, frontlight, LIPC and X assumptions all change.
- Keeping the rootfs permanently writable via `/etc/upstart/system.conf` — that
  change is a debug-only convenience on the dev unit; normal installs should
  keep stock read-only rootfs and run `mntroot rw` per edit (`docs/01-fast-boot-and-ssh.md` section 1.2.4).
- Relying on `/dev/root` for large files (it is nearly full); keep bulky stuff on
  `/mnt/us` or the browser loop image.
