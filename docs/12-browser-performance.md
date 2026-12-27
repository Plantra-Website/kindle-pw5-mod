# 12 — Chromium 112 browser performance notes (Y8 e-ink)

This file records measured browser/video performance on the PW5 and the paint
path analysis, so future work doesn't chase the wrong bottleneck.

## Hardware / stack

- CPU: 4× ARMv7 Cortex-A53, max 1 GHz, governor `performance` (verified
  `scaling_cur_freq = 1000000`).
- RAM: 485,604 kB total; zram swap 512 MiB (about 75 MB used with a browser page
  open and swap free ~448 MB).
- Display: 1236×1648, 8 bpp `StaticGray`/Y8; Xorg `mtk` fbdev driver with
  `FormatEPDC=Y8`, `Rotate=CCW`, `NoAccel=true`, `BackingStore=true`.
- Chromium flags include `--disable-gpu --disable-gpu-compositing
  --force-device-scale-factor=2 --window-size=618,824` (logical window →
  **1236×1648 physical**), `--enable-low-end-device-mode`,
  `--renderer-process-limit=1`.

## Measured numbers (2026-12-27, real device)

A 12 s, 616×462, 60 fps VP8/Vorbis WebM transcode of `badapple.mp4` was played
in the source-built Chromium (the original MP4 is H.264/AAC and cannot play
without proprietary codecs):

| Case | Physical pixels painted/frame | Page rAF | Decoder |
|---|---:|---:|---|
| Idle page (no video) | tiny | **61.5 fps** | — |
| Video at `width:616px` CSS (2× scale) | 1232×924 = 1.14 MP | **9.0 fps** | 165/205 frames dropped |
| Video at `width:308px` CSS (2× scale) | 616×462 = 0.28 MP | **54.3 fps** | 73/531 frames dropped |

Other measurements:
- Same full-size video with `--disable-dev-shm-usage` removed (so Chromium
  could use `/dev/shm`, 237 MB tmpfs): **8.7 fps** vs 9.0 — no meaningful gain.
  IPC shared memory is not the bottleneck.
- Video decoding itself is not the main limit: shrinking the painted video area
  4× increased rAF 6× and brought playback close to real-time. Paint/update
  throughput on this panel/stack is roughly area-proportional (~10–15 MP/s).

## What the rendering path actually does

Checked in Chromium `112.0.5615.49` source:

- `ui/base/x/x11_software_bitmap_presenter.cc` creates an `XShmImagePool` and
  **uses `ColorTypeForVisual(visual_)`**. With our `x11_util.cc` Y8 patch this
  is `kGray_8`; SHM bitmaps are 8 bpp and Skia paints directly into them. It
  does **not** paint N32 and convert per frame in the normal MIT-SHM path.
  (`SoftwareOutputDevice::Resize` has an N32 fallback only if SHM is
  unavailable; verify `/tmp/chrome112.log` has no MIT-SHM failure if this
  matters.)
- `X11CanvasSurface::PresentCanvas(damage)` → `X11SoftwareBitmapPresenter::EndPaint(damage_rect)`
  sends `ShmPutImage` with `src_x/y/width/height` = **the damage rectangle**, not
  always the full window. So Chromium already sends only changed rectangles to
  Xorg; full-screen video/full-page scroll has a large damage rectangle, while
  small DOM/CSS changes should be cheap.
- `mtk_drv.so` exposes only EPDC `FormatEPDC` (`Y8`/`Y8INV`/`RGB565`), `Rotate`,
  and backing-store options; there is no obvious exposed partial-update/refresh
  toggle there. The e-ink/EPDC update appears to be the area-proportional
  limiter together with CPU paint.

## Optimization roadmap (ranked by expected gain)

1. **Minimize damaged physical area**
   - Display video/images near 1:1 physical size or smaller (e.g. a 960×720
     source at CSS 480×360 under 2× scale = 960×720 physical; half-width
     ~616×462 was 54 fps).
   - Avoid upscaling with Skia where possible; use a local HTML wrapper with an
     explicit CSS size instead of a full-width media document.
   - Consider resizing the Chrome window to the visible area above the keyboard
     instead of keeping a full 1236×1648 window behind the 405 px keyboard
     (~25% hidden paint area).
   - `--force-prefers-reduced-motion` / page CSS to suppress large animations.
   - Lower device-scale-factor experiments (1×/1.5×) trade UI size for reduced
     damage on non-fullscreen updates; full-screen damage stays 2 MP.
2. **Gray8-specific paint/decode optimizations (source build)**
   - Video currently decodes to I420, converts to RGB, then paints/scales to
     Gray8. A direct YUV→Gray8 path (or scaling in Y8) for software video could
     cut both conversion and scaling cost — especially for grayscale content
     like Bad Apple where the Y plane is already the luminance.
   - Likewise check image decode/scale paths for RGBA→Gray8 conversion; Skia
     Gray8 image shaders may be slower than N32.
   - Add a temporary log/benchmark around `EndPaint(damage_rect)` to record
     actual damage sizes for pages/scroll/video and verify partial updates.
3. **Chromium runtime flag experiments**
   - `--num-raster-threads=4`, removing `--enable-low-end-device-mode`
     (it may cap raster/worker threads), `--single-process` (IPC/memory,
     test stability), and `--disable-frame-rate-limit` (only useful if paint is
     the limit; can waste CPU).
   - Keep `--disable-gpu*`, `--disable-lcd-text`,
     `--disable-font-subpixel-positioning`, low-end layout flags as-is unless
     benchmarks say otherwise.
4. **Build-level CPU speed**
   - Incremental rebuild with `proprietary_codecs=true`,
     `ffmpeg_branding="Chrome"` to support H.264/AAC MP4 (required for
     `badapple.mp4`), and evaluate H.264 decode vs VP8.
   - Test `use_thin_lto=true` / `is_official_build=true` (and optionally
     `arm_use_thumb=false`) for ~5–15% CPU gains; PGO later if worthwhile.
5. **Storage / memory**
   - `chrome-profile` (41 MB) currently lives inside the loop image on FUSE
     `/mnt/us`; moving it to real `/var/local` ext3 or another non-FUSE path
     may improve page loading/cache/JS code-cache I/O (not paint FPS).
   - Consider 1 GiB zram (512 MiB is ~75 MB used under browser load); stop idle
     Bluetooth/audio daemons during browsing if not listening.
6. **Xorg / kernel**
   - Partial damage reaches X11 already; the remaining limit seems to be
     paint/EPDC cost proportional to area. `mtk_drv` has no exposed fast-path
     knob to try except `BackingStore`/`NoAccel`; changing `NoAccel` or EPDC
     update mode would require deeper driver/kernel reverse engineering and is
     risky.

## Practical expectations

- Static/idle page: ~60 fps loop.
- Small updating region (616×462 physical): ~50 fps.
- Full-width video (1232×924 physical) on this panel/CPU: ~9 fps, regardless of
  codec; 960×720@60 fps is far too heavy—transcode to 480×360/24 fps WebM (or
  H.264 after rebuild) and/or show it at half-width.

## Panel / update path: PW5 is MediaTek hwtcon_v2 (not MXC EPDC)

Follow-up investigation (2026-12-27):

- `fb0` is `/sys/devices/platform/14000000.hwtcon_v2`
  (`compatible = mediatek,hwtcon_v2`), driver `hwtcon_v2`; the waveform is
  `/mnt/wfm/waveform_to_use/400_B158_HLD801_ED068KC5C6_TC.bin.gz`. This is
  MediaTek hwtcon, **not** the older Kindle MXC/EPDC v1 stack, so MXC-specific
  constants/names (e.g. `WFM_A2`/`WFM_DU` timings quoted for MXC) do not map
  1:1. Kernel log shows
  `HWTCON WARN collision task ... inserted after its LUT dependency has been
  released ...` — real LUT/queue contention exists in this driver.
- FBInk (KOReader's bundled binary) explicitly supports MediaTek paths
  (`MXCFB_SEND_UPDATE_MTK`, `FBIO_EINK_UPDATE_DISPLAY_AREA`,
  `FBIO_EINK_UPDATE_DISPLAY`) and `-W/--waveform` modes `A2, DU, GL16, GC16,
  AUTO` (and more on some Kindles). This is the knob for **KOReader/FBInk**
  updates, not for Chromium.
- Xorg's `mtk_drv.so` is a tiny (~18 KB) fbdev driver: its ioctl calls are
  generic fbdev ones (`0x4600`/`0x4601`/`0x4602`/`0x4611` =
  `FBIOGET_VSCREENINFO`, `FBIOPUT_VSCREENINFO`, `FBIOGET_FSCREENINFO`,
  `FBIOBLANK`) plus the EPDC format/rotate setup. It does **not** call
  `MXCFB_SEND_UPDATE*` or waveform/region update ioctls; waveform selection and
  kernel update scheduling for the browser are out of Xorg's hands.

Implications:
- FBInk waveform selection, FBInk DRAM shadow/dirty-rect diffing and
  marker/coalescing would optimize KOReader UI/screensaver updates, but not
  the Chromium → Xorg → `hwtcon_v2` path.
- Chromium already sends only the damage rectangle via MIT-SHM and rasterizes
  directly to 8-bit `kGray_8`. To apply MTK waveform selection (DU/A2 +
  periodic GC16), marker pipelining, shadow-diffing or frame coalescing to the
  browser, we'd need either a patched/alternative Xorg fbdev driver that
  submits hwtcon updates, or a custom Chromium Ozone/display presenter that
  talks to `hwtcon_v2`/FBInk directly — a much bigger project than flag
  tuning. Before attempting it, profile the split between Chromium raster time,
  X11 submit time, and hwtcon completion time, and benchmark FBInk waveform
  timings (DU/A2 vs GC16) on a small rect to confirm what the PW5 driver
  actually honors.
