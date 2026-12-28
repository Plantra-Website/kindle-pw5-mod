# Future modding ideas / maybe list

Backlog of things worth looking into next, grouped by effort and payoff. These are
ideas, not verified instructions — check the relevant docs and keep backups
before trying anything on the device.

## 1. Finish what's already staged (highest value, low risk)

- **Remaining manual checks from waveform/boot work**
  - Visual KOReader page-turn and zone 7↔8 temperature-drift check with the
    scoped waveform profiles when the panel is cooler.
  - Tap the interactive Reboot/Power off menu entries once on the device; the
    shutdown-marker hook path is verified with a synthetic marker.

## 2. Everyday reading / sleep / power

- **Battery-life study and CPU governor tuning (partial 2026-12-27)**
  - Done: `/mnt/us/battery-log.sh` + upstart job log battery/thermal/CPU CSV to
    `/mnt/us/battery-log.csv`; governor benchmark in `docs/10-sleep-and-powerd.md`
    section 10.5 (`ondemand`/`schedplus` lower idle frequency without hurting
    the CPU benchmark; `powersave` is ~1.65× slower; boot stays `performance`).
  - Remaining: unplugged idle-drain and KOReader reading-snappiness comparison
    before changing the boot governor.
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

- **Boot-time audit remaining candidates**
  - Done 2026-12-28: KinAMP player/backend lazy-load; 10 unused stock plugins
    disabled; LIPC wait shim fixes early `lipc-wait-event`/EPIPE busy loop;
    appmgrd mesquite seed marker; iptables backoff; full fallback restore list.
  - Ruled out by profiling: early stock-UI-core stop (cvm/pillow/stored/
    framework/kb are not running during KOReader Lua init); `g_mass_storage`
    modprobe deferral (measured ~0.05 s, not ~0.8 s, and risks USB gadget).
  - Rootfs ext3 warning / offline `e2fsck` (~0.77 s between mount and re-mount
    at ~3.05–3.82 s); needs offline fsck, not live.
  - `/etc/upstart/userstore start` is ~1.0 s before `mounted_userstore` (vfat
    fsck/mount/FUSE); any optimization touches USB recovery path.
  - Residual Lua phase (~8 s): FileManager/widget compile dominates; consider
    deeper lazy-require work or moving more hot dirs into an ext3 cache (watch
    update/staleness caveats). Residual stock contention: `rcm` startup spike,
    `loop0`, `syslog-ng`, `init.exe`; deferred `/mnt/us` `find` spike at ~25 s
    could be delayed further or given idle I/O priority.
  - Manual UI checks pending: Quick Settings, frontlight brightness/warmth,
    open/close returns Home, house icon, waveform zone 7↔8, Reboot/Power off,
    Jobman handoff, missing/failing `reader.lua` in-place fallback test.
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
