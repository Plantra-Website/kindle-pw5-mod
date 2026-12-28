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

- **Boot-time and service audit (deep dive done 2026-12-27)**
  - Optimized: deferred `/mnt/us` tmp cleanup, lazy browser image mount, raw
    waveform cache on `/var/local`, background iptables, PID poll instead of
    `sleep 1`, early hook without `started powerd` + frontlight sysfs guard fix,
    one background iptables block, zram single owner, early-priority frontlight
    patch (no powerd wait), early non-UI bloat stop, lazy Quick settings,
    UI-shown+1 s marker. See `docs/01-fast-boot-and-ssh.md` section 1.5 (Lua
    init ~10.5–11 s, patches ~14–15 s, plugins ~20–21 s, actual UI marker ~22–23 s).
  - Remaining: `g_mass_storage` modprobe (~0.8 s) deferral, rootfs e2fsck/journal
    recovery (~0.75 s), KOReader Lua/plugin load under the stock boot storm,
    KinAMP lazy-loading/prewarm/nice -20/ionice profiling
    (`docs/01-fast-boot-and-ssh.md` section 1.5).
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
