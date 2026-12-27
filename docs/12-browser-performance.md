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
  4× increased rAF 6× and brought playback close to real-time. That rAF gain is
  mostly **Chromium CPU raster/paint** scaling with area; the later direct
  ioctl trace (below) showed the panel waveform duration is largely independent
  of area. rAF is not a measurement of how many times the panel actually
  refreshed.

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
  and backing-store options; it does not submit e-ink updates. The actual panel
  refresh path is `awesome` → `liblab126IGL.so` → `/dev/fb0` hwtcon_v2 ioctls
  (see the profiling section below).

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
6. **Xorg / kernel / IGL**
   - Partial damage reaches X11 already. `mtk_drv` has no fast-path knob and is
     not on the refresh-submit path; `awesome`/`liblab126IGL` is. The practical
     userspace fix is `browser112/eink_tune.c` (LD_PRELOAD shim): reset the
     hwtcon `update_flags` low byte and select a faster waveform (A2) for large
     partial updates. See the profiling section below for measurements.

## Practical expectations

- Static/idle page: ~60 fps loop, no panel refresh when nothing changes.
- rAF is the page/JS loop rate, **not** the panel refresh rate. Direct ioctl
  traces below show the panel itself tops out around ~8.5 updates/s with the
  fastest A2 waveform (~115 ms per waveform) and ~3.4 updates/s with AUTO
  partial (~292 ms), regardless of whether the rect is 0.28 MP or 2 MP.
- Small updating region (616×462 physical): Chromium can loop at ~37–44 fps;
  with `eink_tune` + A2 the panel refreshes ~8.5–9 times/s.
- Full-width video (1232×924 physical) on this panel/CPU: Chromium raster/JS
  is ~9.5 fps (~105 ms/frame); A2 panel updates ~5/s in the same test. 960×720@60
  fps is far too heavy—transcode to 480×360/24 fps WebM (or H.264 after rebuild)
  and/or show it at half-width.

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

## Profiling round 2 (2026-12-27): real refresh path and `eink_tune`

### Who actually submits e-ink updates?

The Xorg `mtk_drv.so` path ends at the framebuffer mapping; it never calls
`MXCFB_SEND_UPDATE_MTK`. Live `/dev/fb0` holders during an X session were
`Xorg`, `awesome`, and `blanket`; `awesome` links `liblab126IGL.so` (the Kindle
graphics/e-ink library), and its symbols include
`ligl_display_eink_v2_refresh_rect`, `prv_display_eink_v2_send_ioctl`,
`prv_display_eink_v2_wait_for_completion_thread`, queues, collision handling,
and `_update_fast_mode_flag_to_driver`.

Confirmed path:

```
Chromium (Y8 SHM damage) -> Xorg mtk fbdev -> XDamage -> awesome
  -> liblab126IGL -> ioctl(/dev/fb0, 0x4060462e) -> hwtcon_v2 -> panel
```

So patching `mtk_drv.so` (or FBInk, which Chromium never uses) cannot change
browser refresh. The effective place for a userspace patch is `liblab126IGL`'s
ioctl boundary, which is what `browser112/eink_tune.c` interposes.

### The `update_flags` bit-0 trap (largest single finding)

`hwtcon_v2` keeps a per-fb `update_flags` byte (`priv+0x1298`), read/written by
`MXCFB_GET/SET_UPDATE_FLAGS_MTK` (`0xc004463c` / `0x4004463b`). On this PW5,
**KOReader leaves update_flags = 1 after it starts/restarts** (observed right
after `browser112.sh` returns to KOReader, and `GET_UPDATE_FLAGS` reports 1).
The kernel's `store_completed_markers()` and `complete_markers_avail()` both do:

```c
if (hwtcon_fb_get_grayscale() == 2 || (update_flags & 1)) return -1; // skip completions
```

When bit 0 is set, no completion markers are stored; `WAIT_FOR_ANY_UPDATE_COMPLETE`
times out after ~2.08 s (`schedule_timeout(200)` jiffies) every time and
`liblab126IGL`'s wait thread falls into a ~4.16 s dispatch loop. In the first
half-width video trace (flags=1) there were only **6 SEND ioctls total and just
1 video update in 10 s**, while `WAIT_ANY` always returned after ~2.08 s with
zero markers. rAF was 32.5 fps, but the panel was essentially not refreshing.

Clearing low byte (`SET_UPDATE_FLAGS = 0x80000000`) makes the same ioctl return
`rc=4` with the completed marker after the real waveform duration, and updates
flow normally. `eink_tune.so` does this in a constructor on load and logs
`INIT reset_update_flags rc=0`, so every X session starts from flags=0 without
touching KOReader or FBInk.

The same constructor reset matters whenever X is restarted: after returning to
KOReader, querying `fbvinfo` showed flags=1 again, and clearing it manually
stayed 0 while KOReader ran. So this is not a one-time cleanup; it must happen
at browser/X start.

### Measured waveform durations (real PW5, ioctl trace)

Direct timestamps around `MXCFB_SEND_UPDATE_MTK` (0x4060462e) and
`WAIT_FOR_ANY_UPDATE_COMPLETE` (0xc0044637), with flags cleared. Durations are
wall time from SEND return to marker-completion wakeup; ioctl submit itself was
mostly **0.1–5 ms** (worst ~22 ms), so submit overhead is negligible.

| Waveform (partial, umode=0) | Rect tested | Completion (median) | Notes |
|---|---:|---:|---|
| AUTO (257) | 616×462 / 1236×1648 | **~292 ms** (full GC16 flash ~365 ms) | default IGL choice |
| A2 (6) | 616×462 | **~115 ms** | 1-bit; needs `EPDC_FLAG_FORCE_MONOCHROME` (0x2) |
| A2 (6) | 1236×1648 full screen | **~113 ms** | essentially area-independent |
| DU (1) | 616×462 | **~210 ms** | grayscale |
| DU4 (7) | 616×462 | **~915 ms** (tail) | unexpectedly slow; avoid |

Panel completion time is dominated by the waveform LUT, not by pixel count over
this range. That corrects the earlier assumption that panel refresh cost is
area-proportional; Chromium CPU raster does scale with area, but the panel's
fixed waveform duration (~115 ms A2 floor) dominates actual screen refresh rate.
`liblab126IGL` serializes one in-flight update (wait thread sends the next queued
update after the previous marker completes), so panel rate is roughly
`1 / waveform_duration` (~8.5 updates/s for A2, ~3.4/s for AUTO, ~1.1/s for DU4).

### Video benchmark matrix (badapple WebM, 616×462 source)

`w=308` CSS = 616×462 physical; `w=616` CSS = 1232×924 physical.

| Setup | Video SENDs / span | Video interval median | rAF | Decoder (frames / dropped) |
|---|---:|---:|---:|---:|
| flags=1 (stuck), w=308, AUTO | 1 / 10 s (6 total SENDs) | — | 32.5 fps | 458 / 234 |
| flags=0, w=308, AUTO | 42 / 9.26 s (4.5/s) | 295 ms | 43.8 fps | 516 / 174 |
| flags=0, w=308, A2 | 104 / 11.12 s (9.4/s) | 119 ms | 36.9–40.5 fps | ~500–523 / ~215–228 |
| flags=0, w=308, DU | 58 / 9.46 s (6.1/s) | 213 ms | 36.9 fps | 483 / 197 |
| flags=0, w=308, DU4 | 10 / 10.24 s (1.0/s) | 915 ms | 37.1 fps | 457 / 157 |
| flags=0, w=616, A2 | 48 / 10.18 s (4.7/s) | 172 ms (wait median 119 ms) | 9.5 fps | 500 / 371 |
| flags=0, idle page, A2/auto | no video updates | — | 56.3 fps | — |

Interpretation:

- **Half-width video**: Chromium can produce ~37–44 rAF fps, but with AUTO the
  panel only updates ~4.5 times/s; A2 raises it to ~9 times/s (limited by the
  ~115 ms waveform + IGL's one-in-flight wait). This is the main improvement.
- **Full-width video**: rAF stays ~9.5 fps regardless of waveform (~105 ms
  Chromium raster/frame), so panel A2 (~5 updates/s in this run) is close to
  the paint rate; making the video smaller helps rAF much more than changing
  waveform. Full-width rAF is Chromium-paint-bound, not panel-bound.
- **Small UI updates** (e.g. 96×74 KB toggle, 7,104 px) should stay grayscale
  AUTO; force A2 only for large partial updates.

### Implementation: `browser112/eink_tune.c`

A ~68 KB libc-free ARMhf `LD_PRELOAD` shim (`eink_tune.so`) loaded via
`/etc/upstart/x.conf` into lxinit/Xorg/awesome/blanket:

- Constructor opens `/dev/fb0`, issues `MXCFB_SET_UPDATE_FLAGS_MTK` with
  `0x80000000` (clears the low byte/hwtcon update_flags bug before IGL starts).
- Interposes `ioctl`: for `MXCFB_SEND_UPDATE_MTK` partial AUTO updates with area
  ≥ `EINK_TUNE_MIN_AREA`, sets waveform to `EINK_TUNE_WAVE_PARTIAL` (6=A2 by
  default) and ORs `EPDC_FLAG_FORCE_MONOCHROME` (0x2) when A2. Small UI updates
  remain AUTO. Full-screen GC16 flashes are untouched.
- Optional `EINK_TUNE_LOG=/path` traces SEND/WAIT timing; disabled in production
  (the hot path skips formatting/timing when no log fd is open).

Installed config on the device (`/etc/upstart/x.conf`, repo copy in
`device/etc/upstart/x.conf`):

```
env LD_PRELOAD=/mnt/us/browser112/eink_tune.so
env EINK_TUNE_WAVE_PARTIAL=6
env EINK_TUNE_MIN_AREA=100000
```

Verified with flags artificially set to 1 before launch: constructor reset
flags to 0, large (≥100k px) partial updates became A2 (`257->6`,
flags `0x2`), small UI updates stayed AUTO (`257->257`), and after the run
`fbvinfo` showed flags=0. No `/var/local` log is written when
`EINK_TUNE_LOG` is unset.

Tuning knobs: `EINK_TUNE_WAVE_PARTIAL` (6=A2 fastest/1-bit, 1=DU grayscale
~210 ms, leave unset for AUTO), `EINK_TUNE_MIN_AREA` (100000 keeps small UI
grayscale), `EINK_TUNE_RESET_FLAGS=0` to disable constructor reset,
`EINK_TUNE_LOG=/tmp/...` for tracing only. A2 is 1-bit monochrome; expect harsher
video/ghosting than AUTO. If that is unacceptable, use DU (1) or leave 0; check
whether IGL's existing repair/GC16 behavior needs a periodic full flash when A2
is forced.

### Remaining optimization paths

1. **Beyond ~8.5 updates/s**: IGL waits for each marker before sending the next
   update. The kernel has multiple LUTs/collision tracking and can pipeline, but
   the measured A2 completion floor is ~115 ms; pipelining can only recover the
   small gap and risks collisions/artifacts. Would need a custom updater or
   patched IGL wait logic plus periodic GC16 clears, and testing for ghosting.
2. **Chromium paint speed** (full-width is ~105 ms/frame): Gray8 video/image
   path, reduce draw area/window size (hide keyboard area), fewer raster threads
   experiments; this is where full-width rAF gains live.
3. **H.264/AAC build** (`proprietary_codecs=true`, `ffmpeg_branding="Chrome"`)
   still needed for MP4 playback, not for FPS directly.
4. **Visual/ghosting test of A2** on real pages/video; fall back to DU or AUTO
   per taste.
5. **Test suite**: keep the benchmark page/HTTP reporter and trace logs out of
   the repo; `eink_tune.so` should remain optional/toggleable via x.conf so a
   stock X session can be restored by removing the LD_PRELOAD env lines.

## Profiling round 3 (2026-12-27): cleanup, DU/A2, full-width Chromium, IGL scheduling

### A2 ghosting cleanup in `eink_tune.c`

Implemented in the shim (defaults on):

- `idle_clean` (`EINK_TUNE_IDLE_CLEAN=1`): first partial AUTO update after a
  pause (`EINK_TUNE_IDLE_MS`, default **600 ms**) uses `clean_wave` (default
  `257` AUTO partial, grayscale) instead of A2. If the previous update was fast
  and `union_idle=1`, the rect is unioned (clamped to 1236×1648) with the last
  fast rect so the quantized region is repainted in grayscale.
- `EINK_TUNE_CLEAN_EVERY=24`: every 24th update in a rapid burst uses `clean_wave`
  as a grayscale cleanup frame; `0` disables periodic cleanup.
- `EINK_TUNE_UNION_IDLE=1`: first small partial update after a pause also
  repaints `union(last_fast_rect, current_rect)` in AUTO (fallback for when a
  small tap follows video/scroll). Tested indirectly: IGL usually coalesces the
  first post-video damage into a large rect, which takes the `clean-idle` path
  directly (`tag=clean-idle` observed on 1.2–3 s gaps; `tag=clean-nth` observed
  every 24 fast frames).
- Important bug found while tuning: an idle threshold of **300 ms** made cleanup
  self-sustaining, because an AUTO cleanup itself takes ~330 ms, so every next
  update was >300 ms later and also got cleaned, never returning to A2. The
  threshold must exceed the cleanup waveform duration; default is now **600 ms**.
- Cleanup runs on the next `SEND_UPDATE_MTK`/damage. No background timer thread
  was added because it would need a marker outside IGL’s allocator and could
  race IGL’s completion-marker queue.

### DU vs A2 and split thresholds

`EINK_TUNE_WAVE_MED` + `EINK_TUNE_LARGE_AREA` implement an optional two-tier
policy: medium rects use `WAVE_MED`, very large rects use `WAVE_PARTIAL`.
Verified with `WAVE_MED=1` (DU), `LARGE_AREA=400000`, `WAVE_PARTIAL=6` (A2):
half-width video rect (616×462, 284,592 px) used DU (`257->1`, 27 SENDs) while
full-screen/large updates (>400k px) used A2 (`257->6`, 4 SENDs). Default config
leaves `WAVE_MED` unset (A2 for all ≥100k px) for video speed.

Scroll test (text-heavy 3000-line page, full-screen auto-scroll, 6 s):

| Waveform for large partial | rAF | Fast SENDs | Observed behavior |
|---|---:|---:|---|
| A2 (6) | 0.69 fps (5 frames/7.26 s) | 31 | 1 clean-nth, 5 clean-idle |
| DU (1) | 0.88 fps (6 frames/6.86 s) | 18 | 4 clean-idle |

Full-screen text scroll is **Chromium paint-bound** (~1.1–1.4 s/frame), not
panel-bound; DU vs A2 barely matters for rAF, though A2 produces ~1.7× more
panel updates. Half-width video with DU kept rAF ~34 fps vs ~37–40 fps with
A2; DU is a reasonable grayscale fallback for medium UI rects via `WAVE_MED=1`.

### Why full-width video is ~9 fps: Chromium software compositor, not Xorg

Full-width baseline (`w=616` CSS at DSF=2 → 1232×924 physical, 10 s clip,
production config):

| Measurement | Result |
|---|---:|
| rAF | 8.96–9.09 fps |
| Decoder frames / dropped | 490 / 309 |
| `gpu-process` CPU | **437 ticks / 5 s (~87% of one core)** |
| renderer CPU | 246 ticks / 5 s (~49% of one core) |
| Xorg CPU | 18 ticks / 5 s (~3.6% of one core) |
| awesome CPU | 5 ticks / 5 s (~1%) |
| Total Chromium+X | ~1.4 cores of 4 |

- **No ShadowFB / no Xorg conversion:** `mtk_drv.so` imports no shadowfb
  symbols, Xorg log shows `Depth 8`, `StaticGray`, `FormatEPDC=Y8`, direct
  `fbdevHWMapVidmem` mapping, and only `BackingStore`/`NoAccel` options. Xorg
  and awesome together are <5% of CPU; the cost is in Chromium's software
  compositor (`--type=gpu-process`) plus renderer.
- `image-rendering: pixelated` on the video: rAF 8.35 fps vs 9.09 baseline, no
  gain (GPU-process ~467 ticks). Bilinear scaling is not the main cost.
- Canvas test (no VP8 decode; 616×462 canvas CSS-scaled to 616px at DSF2):
  rAF **3.86 fps**, renderer 282 ticks, gpu-process 257 ticks. Removing video
  decode makes rAF *worse*; VP8 decode is not the full-width bottleneck.
- DSF test (same physical 1232×924 video):
  - DSF=2, window 618×824, video CSS 616px: rAF 9.09, gpu-process 437 ticks,
    renderer 246 ticks.
  - **DSF=1**, window 1236×1648, video CSS 1232px: rAF **11.85**, gpu-process
    **224 ticks**, renderer **153 ticks**. DSF=2 adds roughly 2× compositing CPU
    at identical physical video pixels. Trade-off: at DSF=1 a 1236-CSS-px page
    fills the screen but UI text is physically half-size unless page zoom/CSS is
    adjusted.
  - DSF=1.5, window 824×1099, video CSS 821px: rAF 9.33, gpu-process 411 ticks,
    renderer 273 ticks; fractional DSF gives no gain.
- Raster flags test: `--num-raster-threads=4` and removing
  `--enable-low-end-device-mode` gave rAF **8.17 fps** vs 9.09 baseline (CPU
  slightly lower: gpu 393 / renderer 236 ticks) — no rAF gain, reverted. Keep
  current flags.

### IGL serialization / XDamage coalescing

From trace + `liblab126IGL.so` disassembly:

- `lxinit` sets `MXCFB_SET_UPDATE_SCHEME` (`0x40044632`) = **2**
  (`QUEUE_AND_MERGE`) at X start; IGL’s queue merges/coalesces overlapping or
  adjacent damages, which is why a small DOM change can arrive as a large
  1232×1500-ish rect.
- `liblab126IGL.so` has no `getenv` import and no poll loop; it is event-driven
  by XDamage and uses a dedicated wait thread. For each submitted update the
  sequence is `SEND_UPDATE_MTK` → `WAIT_FOR_ANY_UPDATE_COMPLETE` (same marker);
  the next queued SEND happens only after that wait returns. IGL does **not**
  use the per-marker `WAIT_FOR_UPDATE_COMPLETE` on the hot path (only
  `0xc0044637` wait-any appears in traces).
- Half-width A2 (no cleanup): wait median **115 ms**, next SEND median **~4 ms**
  after wait return → essentially no idle gap; the wait is the frame limit.
- Full-width A2 current runs: wait median **~142 ms** (earlier run ~119 ms;
  waveform timing varies), next SEND median **15–28 ms** after wait return.
  Part of that gap is Chromium frame availability; part is IGL thread/wakeup.
  Thus pipelining could only recover the small post-wait gap and would overlap
  updates, risking collisions/ghosting; not implemented.
- No hidden IGL env tunables or debug params for the wait thread were found.
  The Lua layer calls `ligl.display_damage_notify()` immediately on XDamage;
  T0/T1 timers are only used for window/app triggers, not normal browser frames.

### Hardware / thermal headroom

- CPU governor: `performance` on both cpu0/cpu1 clusters; current frequency
  **1,000,000 kHz** on all cores (no scaling down).
- Thermal at check time: `mtktscpu` 25.2°C, `mtktsAP` 23.0°C, PCB ~22°C; battery
  22°C. No thermal throttling observed. CPU is not the missing headroom; the
  remaining full-width cost is software compositing work in Chromium.

### Notes for future work

- If visual quality with A2 is unacceptable, `EINK_TUNE_WAVE_PARTIAL=1` (DU) or
  the `WAVE_MED`/`LARGE_AREA` split are available without code changes.
- Potential full-width improvement: reduce Chromium software compositor work
  (Gray8/video layer path, DSF/zoom strategy, hiding keyboard area) rather than
  touching Xorg or hwtcon.
- `eink_tune.so` production config writes no log; tracing requires adding
  `EINK_TUNE_LOG=/var/local/ioctl_trace.log` temporarily.
