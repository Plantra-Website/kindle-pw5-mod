# Chromium 112 browser for Kindle PW5 (8-bit Y8 Xorg)

**In plain English:** A source-built Chromium 112 browser for the Kindle's 8-bit grayscale display, launched from KOReader with an on-screen keyboard and e-ink refresh tuning. It also documents the browser cleanup policy, restore-bubble fix and staged waveform profiles.

**Risk:** medium — changes browser launch flags, the X-session refresh shim and staged waveform files; production keeps the stock waveform until profile switching is wired.

## In this document
- **B.1** What this does — why Chromium needs a Y8 build
- **B.2** Files and refresh shim — launchers, patches, `eink_tune` behavior/config
- **B.3** Device paths — chroot, launchers, profile files and backups
- **B.4** Reference — Chromium 112 source-build notes

## B.1 What this does

Stock Kindle PW5 Xorg runs an 8-bit `StaticGray` / `Y8` visual. Chromium 112
otherwise picks a TrueColor visual and fails or renders incorrectly, so it needs
to render Skia in `kGray_8`.

## B.2 Files and refresh shim

- `chromium-112-kindle-y8.patch` — source patch for Chromium `112.0.5615.49`
  (`ui/base/x/x11_util.cc`: return `kGray_8_SkColorType` for 8-bit StaticGray and
  clear `visual_has_alpha` for StaticGray/GrayScale). This is the clean fix for
  the armv7 source build.
- `browser112.koplugin/` — KOReader Tools → Web browser entry. Runs
  `/mnt/us/browser112/browser112.sh`.
- `browser112.sh` — KOReader-aware wrapper: stops KOReader, starts the on-demand
  X session (`/sbin/start x`), runs `chrome112.sh`, then stops X, restores 8 bpp
  and restarts KOReader.
- `chrome112.sh` — mounts the `/var/local/browser112` Ubuntu 18.04 armhf chroot
  (Chromium 112), starts `matchbox-keyboard --daemon`, launches the floating
  `KB` toggle button (`kb_toggle.lua`), launches Chromium with a 2x scale in a
  618×824 window at 0,0, and keeps its X title on the `com.lab126.browser`
  application layer. Also suppresses the "Restore pages?" bubble after the
  usual SIGKILL exit: `--hide-crash-restore-bubble` plus resetting
  `profile.exit_type` from `Crashed` to `Normal` in the profile Preferences
  before launch.
- `kb_toggle.lua` — small host-GTK2 floating `KB` button (bottom-right, just
  above the keyboard) that sends `_MB_IM_INVOKER_COMMAND` Toggle to the
  matchbox-keyboard daemon, letting you hide/show the on-screen keyboard. Also
  accepts `--show` / `--hide` / `--toggle` for CLI use.
- `make_waveform_profiles.py` — generates scoped waveform profiles from the real
  decompressed `400_B158...` `.wbf` blob (not committed to the repo):
  `400_B158_browser.bin.gz`, `400_B158_koreader.bin.gz`, and
  `400_B158_stock.bin.gz`. Only per-zone/slot frame counts are changed.
- `eink_tune.c` — libc-free ARMhf `LD_PRELOAD` shim for the real PW5 refresh path
  (`awesome` → `liblab126IGL` → `/dev/fb0` hwtcon_v2). It clears the
  `update_flags` low byte that KOReader/FBInk leaves set (otherwise
  `WAIT_FOR_ANY_UPDATE_COMPLETE` times out every ~2 s and IGL sends only ~one
  update every 4 s), and optionally overrides large AUTO partial updates
  (≥ `EINK_TUNE_MIN_AREA` px) to A2 (~115 ms vs ~292 ms AUTO). Small UI updates
  stay grayscale AUTO. Build:

  ```sh
  arm-linux-gnueabihf-gcc -nostdlib -shared -fPIC -O2 \
    -fno-stack-protector -fno-builtin -o eink_tune.so eink_tune.c
  cp eink_tune.so /mnt/us/browser112/eink_tune.so
  ```

  `device/etc/upstart/x.conf` loads it with:

  ```
  env LD_PRELOAD=/mnt/us/browser112/eink_tune.so
  env EINK_TUNE_WAVE_PARTIAL=6
  env EINK_TUNE_MIN_AREA=100000
  env EINK_TUNE_IDLE_WAVE=2
  env EINK_TUNE_IDLE_FULL=1
  env EINK_TUNE_IDLE_UMODE=1
  ```

  Set `EINK_TUNE_WAVE_PARTIAL=1` for DU (~210 ms grayscale) or leave it unset
  for AUTO. For a two-tier policy, set `EINK_TUNE_WAVE_MED=1` and
  `EINK_TUNE_LARGE_AREA=400000`: medium rects (100k–400k px) use DU and very
  large rects (>400k px, e.g. full-page scroll or full-width video) use A2.

  **A2 ghosting cleanup (defaults on):**
  - `EINK_TUNE_IDLE_CLEAN=1` — the first partial update after a pause
    (`EINK_TUNE_IDLE_MS`, default 600 ms) uses idle cleanup instead of A2; with
    `EINK_TUNE_UNION_IDLE=1` the rect is unioned with the last fast rect. By
    default this uses `EINK_TUNE_CLEAN_WAVE=257` (AUTO grayscale); production
    overrides it with `EINK_TUNE_IDLE_WAVE=2`, `EINK_TUNE_IDLE_FULL=1` and
    `EINK_TUNE_IDLE_UMODE=1` for one full-panel GC16 `umode=1` pass. The idle
    threshold must stay above cleanup duration; 300 ms caused AUTO cleanup to
    self-sustain.
  - `EINK_TUNE_CLEAN_EVERY=24` — every 24th update in a rapid burst uses
    partial AUTO (`EINK_TUNE_CLEAN_WAVE=257`) on the damaged/video rect as a
    non-flashing cleanup frame; 0 disables periodic cleanup.
  - `EINK_TUNE_CLEAN_WAVE=257` — periodic cleanup waveform (AUTO partial;
    stays on the damaged/video rect so it does not flash the whole panel).
  - `EINK_TUNE_CLEAN_FULL=0`, `EINK_TUNE_CLEAN_UMODE` — optional general
    expansion of any cleanup to full panel and/or update_mode override.
  - `EINK_TUNE_IDLE_WAVE=2`, `EINK_TUNE_IDLE_FULL=1`, `EINK_TUNE_IDLE_UMODE=1`
    — production settings for `clean-idle`/`clean-union`: one full-panel GC16
    full-update pass after a pause/burst end. Verified to clear paused video
    ghosting and tab-bar residue in one pass. **Do not** apply this full-panel
    GC16 to every-24 periodic cleanup during active video: it produced a
    visible black flash every ~3 s and worse frame stacking afterwards.
  - Cleanup is triggered on the next `SEND_UPDATE_MTK`/damage; there is no
    background timer (a timer would need its own marker and would race IGL's
    marker queue).

  Add `EINK_TUNE_LOG=/tmp/eink_tune.log` only for profiling. A2 is 1-bit; see
  `docs/12-browser-performance.md` for browser/cleanup behavior and
  `docs/13-eink-panel-and-waveform.md` for panel timing and waveform work.

## B.3 Device paths

- `/var/local/browser112` — Ubuntu 18.04 armhf chroot with Chromium 112
  (`/var/local/browser112/usr/lib/chromium-browser/chromium-browser`).
- `/mnt/us/browser112/browser112.sh`, `chrome112.sh` — launchers.
- `/mnt/us/browser112/eink_tune.so` — compiled refresh shim (loaded by x.conf).
- `/mnt/us/browser112/400_B158_browser.bin.gz`,
  `400_B158_koreader.bin.gz`, `400_B158_stock.bin.gz` — scoped waveform
  profiles generated by `make_waveform_profiles.py` (production still stock;
  browser/boot profile switching not wired yet).
- `/mnt/us/koreader/plugins/browser112.koplugin/` — KOReader menu plugin.
- `/mnt/us/documents/Downloads` — Chromium downloads (symlinked into the chroot).
- `/mnt/us/backups/chromium-browser.112.orig` — stock Ubuntu 18.04 Chromium
  payload backup. The live chroot now uses the source-built Chromium 112
  (`112.0.5615.49`) with the Y8 patch from `chromium-112-kindle-y8.patch`.

## B.4 Reference: Chromium 112 source-build notes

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
image uses ~366 MB used / ~562 MB free (39% used; measured 2026-12-27). Old Ubuntu Chromium package
payload backup: `/tmp/kindle-old-chromium112/` on the Mac and
`/mnt/us/backups/chromium-browser.112.orig` on the Kindle.
