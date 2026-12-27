# Chromium 112 browser for Kindle PW5 (8-bit Y8 Xorg)

Stock Kindle PW5 Xorg runs an 8-bit `StaticGray` / `Y8` visual. Chromium 112
otherwise picks a TrueColor visual and fails or renders incorrectly, so it needs
to render Skia in `kGray_8`.

## Files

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
  application layer.
- `kb_toggle.lua` — small host-GTK2 floating `KB` button (bottom-right, just
  above the keyboard) that sends `_MB_IM_INVOKER_COMMAND` Toggle to the
  matchbox-keyboard daemon, letting you hide/show the on-screen keyboard. Also
  accepts `--show` / `--hide` / `--toggle` for CLI use.

## Device paths

- `/var/local/browser112` — Ubuntu 18.04 armhf chroot with Chromium 112
  (`/var/local/browser112/usr/lib/chromium-browser/chromium-browser`).
- `/mnt/us/browser112/browser112.sh`, `chrome112.sh` — launchers.
- `/mnt/us/koreader/plugins/browser112.koplugin/` — KOReader menu plugin.
- `/mnt/us/documents/Downloads` — Chromium downloads (symlinked into the chroot).

Until the clean source build replaces it, the installed binary has the Y8 fix at
file offset `0x3ff3c32` (`00 20` → `0c 20`, `movs r0,#0` → `movs r0,#12` =
`kGray_8`). Stock backup on the Kindle:
`/mnt/us/backups/chromium-browser.112.orig`.
