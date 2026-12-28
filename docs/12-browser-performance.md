# 12 — Chromium 112 browser performance

**In plain English:** Describes how Chromium draws to the Kindle's 8-bit e-ink display, how the browser refresh shim speeds up large updates and cleans up ghosting, and what video performance and artifacts were measured. Panel-level waveform work lives in a separate document.

**Risk:** medium — the refresh shim is preloaded into the X session and changes waveform/cleanup ioctls; keep the stock configuration for rollback.

## In this document
- **12.1** Summary and stack — what runs where
- **12.2** Rendering path and `eink_tune` behavior — draw path, flags reset, cleanup policy
- **12.3** Video artifacts and benchmarks — measured behavior and known ghosting
- **12.4** Reference — ruled-out experiments, staged profiles and next steps

## 12.1 Summary and stack

This is the current reference for Chromium 112/browser performance, refresh
cleanup and the `eink_tune` shim on the PW5. Panel timing, hwtcon internals and
waveform profiles live in `docs/13-eink-panel-and-waveform.md` sections
13.2–13.4. Update this file in place when new results replace old ones.

### 12.1.1 Hardware / software stack

- CPU: 4× ARMv7 Cortex-A53, max 1 GHz; governor `performance` on both CPU
  clusters, 1,000,000 kHz during use. Thermal at check: `mtktscpu` ~25 °C,
  `mtktsAP` ~23 °C, PCB ~22 °C; no throttling.
- RAM: 485,604 kB total; 512 MiB zram swap. With browser closed: ~358 MB
  `MemAvailable`, ~12 kB swap used. 512 MiB zram is ample; no memory pressure
  observed during paint-bound tests.
- Display: 1236×1648, 8 bpp `StaticGray`/Y8; Xorg 1.8.2 `mtk` fbdev driver with
  `FormatEPDC=Y8`, `Rotate=CCW`, `NoAccel=true`, `BackingStore=true`.
  No ShadowFB.
- Chromium: source-built `112.0.5615.49`, armhf, Y8 patch
  (`browser112/chromium-112-kindle-y8.patch`). Launcher flags:
  `--disable-gpu --disable-gpu-compositing --force-device-scale-factor=2
  --window-size=618,824` (logical window → **1236×1648 physical**),
  `--enable-low-end-device-mode`, `--renderer-process-limit=1`.

## 12.2 Rendering path and `eink_tune` behavior

### 12.2.1 Verified rendering and refresh path

```
Chromium Y8 SHM damage
  → Xorg mtk fbdev (direct /dev/fb0 mapping, no ShadowFB)
  → XDamage
  → awesome (XDamage signal → ligl.display_damage_notify)
  → liblab126IGL.so (update queue, marker/wait thread)
  → ioctl(/dev/fb0, 0x4060462e MXCFB_SEND_UPDATE_MTK)
  → hwtcon_v2 (MediaTek hwtcon, not MXC EPDC)
  → e-ink panel
```

Key facts:

- Chromium's X11 software bitmap presenter creates an `XShmImagePool` and uses
  `ColorTypeForVisual(visual_)`. With the Y8 patch this is `kGray_8`: Skia paints
  directly into 8-bit SHM bitmaps; there is no N32→gray per-frame conversion in
  the normal MIT-SHM path.
- `X11CanvasSurface::PresentCanvas(damage)` →
  `X11SoftwareBitmapPresenter::EndPaint(damage_rect)` sends `ShmPutImage` for the
  **damage rectangle**, not the full window. Small DOM/CSS changes send small
  rects; video/full-page scroll sends large rects.
- Xorg's `mtk_drv.so` only sets up the fbdev Y8 mapping and does not call
  `MXCFB_SEND_UPDATE*`; FBInk is not on Chromium's path. `lxinit` sets hwtcon
  update scheme = 2 (`QUEUE_AND_MERGE`).
- `liblab126IGL.so` is event-driven by XDamage; it has no `getenv` import and no
  configurable poll loop. Its queue merges/coalesces overlapping or adjacent
  damage, which is why small DOM changes can arrive as large rects (commonly
  ~1232×1500 physical) at the ioctl layer.
- IGL submits an update and then calls
  `WAIT_FOR_ANY_UPDATE_COMPLETE` (`0xc0044637`) for that marker; the next queued
  SEND happens only after the wait returns. It does not use per-marker
  `WAIT_FOR_UPDATE_COMPLETE` on the hot path. Trace examples: half-width A2 wait
  median ~115 ms in earlier runs (isolated probe ~143 ms at current temperature),
  next SEND median ~4 ms after wait return; full-width A2 wait median
  ~119–142 ms (varies), next SEND ~15–28 ms after wait return.
- `hwtcon_v2` keeps an `update_flags` low byte (`priv+0x1298`). **KOReader leaves
  it set to 1 after startup/restart.** When bit 0 is set,
  `store_completed_markers()` / `complete_markers_avail()` skip completion
  markers, so `WAIT_FOR_ANY_UPDATE_COMPLETE` times out at ~2.08 s
  (`schedule_timeout(200)` jiffies) every time and IGL falls into a ~4.16 s
  dispatch loop. With flags stuck at 1, a 10 s half-width video produced only
  **6 SENDs total and 1 video update**. This must be reset at every X start.

### 12.2.2 Implemented optimization: `browser112/eink_tune.c`

`eink_tune.so` is a libc-free ARMhf `LD_PRELOAD` shim loaded via
`/etc/upstart/x.conf` into lxinit/Xorg/awesome/blanket. Source is
`browser112/eink_tune.c`.

Build:

```sh
arm-linux-gnueabihf-gcc -nostdlib -shared -fPIC -O2 \
  -fno-stack-protector -fno-builtin -o eink_tune.so eink_tune.c
cp eink_tune.so /mnt/us/browser112/eink_tune.so
```

Production config (`/mnt/us/browser112/eink_tune.so`):

```
env LD_PRELOAD=/mnt/us/browser112/eink_tune.so
env EINK_TUNE_WAVE_PARTIAL=6
env EINK_TUNE_MIN_AREA=100000
env EINK_TUNE_IDLE_WAVE=2
env EINK_TUNE_IDLE_FULL=1
env EINK_TUNE_IDLE_UMODE=1
```

In stock fallback mode (`/var/tmp/koreader_stock_mode`), `x.conf` unsets
`LD_PRELOAD` before starting X so the Amazon UI runs without `eink_tune` tuning.

Behavior:

1. **Constructor** opens `/dev/fb0` and sends `MXCFB_SET_UPDATE_FLAGS_MTK`
   (`0x4004463b`) with `0x80000000`, clearing the low byte of `update_flags`
   before IGL starts. Verified: flags set to 1 before launch are 0 during the
   session, and completion markers are returned normally.
2. **Waveform override** on `MXCFB_SEND_UPDATE_MTK`:
   - partial `AUTO` (`waveform_mode=257`, `update_mode=0`) updates with area ≥
     `EINK_TUNE_MIN_AREA` use `EINK_TUNE_WAVE_PARTIAL`;
   - A2 (`6`) also sets `EPDC_FLAG_FORCE_MONOCHROME` (`0x2`);
   - small UI updates (e.g. 96×74 KB toggle) and full GC16 flashes stay
     untouched.
3. **A2 ghosting cleanup** (defaults on):
   - `EINK_TUNE_IDLE_CLEAN=1`: first partial AUTO update after a pause
     (`EINK_TUNE_IDLE_MS`, default **600 ms**) uses `EINK_TUNE_CLEAN_WAVE`
     (default `257`, AUTO grayscale). If the previous update was fast and
     `EINK_TUNE_UNION_IDLE=1`, the rect is unioned (clamped to 1236×1648) with
     the last fast rect.
   - `EINK_TUNE_CLEAN_EVERY=24`: every 24th update in a rapid burst is an AUTO
     grayscale cleanup frame; 0 disables periodic cleanup.
   - `EINK_TUNE_CLEAN_WAVE=257`: periodic cleanup waveform (partial AUTO on
     the damaged/video rect; non-flashing).
   - `EINK_TUNE_CLEAN_FULL=0`, `EINK_TUNE_CLEAN_UMODE` — optional general
     full-panel/update_mode overrides for cleanups.
   - `EINK_TUNE_IDLE_WAVE=2`, `EINK_TUNE_IDLE_FULL=1`, `EINK_TUNE_IDLE_UMODE=1`
     — production settings for idle/union cleanup (`clean-idle`/`clean-union`):
     one full-panel GC16 full-update pass. Cleared paused video ghosting and tab
     bar residue in one pass.
   - **Do not** set periodic `clean-nth` to full-panel GC16: every-24 full-panel
     GC16 during active video caused a black flash every ~3 s and made stacking
     worse after each flash.
   - Cleanup runs on the next SEND/damage; there is no background timer (it
     would need a marker outside IGL's allocator and could race IGL's marker
     queue).
   - **Idle threshold bug to remember:** 300 ms made cleanup self-sustaining
     because an AUTO cleanup itself takes ~330 ms, so every next update looked
     paused. Default is 600 ms, above the cleanup waveform duration.
4. **Optional two-tier waveform policy:** `EINK_TUNE_WAVE_MED` +
   `EINK_TUNE_LARGE_AREA` (default 400000). Example `WAVE_MED=1`,
   `LARGE_AREA=400000`, `WAVE_PARTIAL=6`: medium rects (100k–400k px) use DU,
   very large rects (>400k px) use A2. Default leaves `WAVE_MED` unset (A2 for
   all ≥100k px) for video speed.
5. Optional timing/damage trace with `EINK_TUNE_LOG=/path`; production config
   writes no log. Tags in trace: `fast`, `clean-idle`, `clean-nth`,
   `clean-union`, `none`.

Verified trace behavior: large updates use A2; small UI stays AUTO;
`clean-nth` fires every 24 fast frames; `clean-idle` fires after pauses of
1.2–3 s. IGL normally coalesces the first post-video small update into a large
rect, which takes `clean-idle` directly; `clean-union` is the fallback when a
truly small update arrives first.

### 12.2.3 Panel timing and waveform work

Panel-level timing, isolated `/dev/fb0` probes, `/proc/hwtcon` audit, waveform
format, stress results and scoped profiles are in
`docs/13-eink-panel-and-waveform.md` sections 13.2–13.4.

## 12.3 Video artifacts and benchmarks

### 12.3.1 Browser video artifact diagnosis and cleanup policy

During Chromium video tests, two visual issues were investigated independently
of the waveform frame-count experiments:

- **Stacked random-frame fragments** appeared during active A2 video. DU (`1`)
  removed the stacked fragments but was slower; A2, AUTO and 9 fps-matched
  video all still showed the moving-edge ghosting. Re-encoding a 15 s test clip
  to a true 9 fps (`BadApple_9fps_test.webm`) made motion smoother but left the
  edge artifact essentially unchanged.
- **Static/current frame was correct:** a paused frame X root capture (`xwd`)
  matched the decoded WebM frame at the paused time pixel-for-pixel (MSE 0.0;
  220 unique grayscale values). Static test pages rendered all edges, corners
  and grayscale bars correctly; only the tab bar had minor retention.
- **Residual ghosting after pause** showed as faint 1px outlines/stacked edges.
  A single full-panel GC16 with `update_mode=0` left residue; a following
  full-panel GC16 with `update_mode=1` cleared the paused frame and tab bar
  completely. Cleanup triggered as final idle/union update with `wave=2`,
  `update_mode=1` and the full-panel rect gave a perfect paused frame/tab bar.
- **Rejected:** full-panel GC16 every 24 fast frames during active video — it
  flashed black every ~3 s and the next A2 frames stacked worse after each
  flash. Production therefore keeps periodic `clean-nth` as partial AUTO on the
  video rect and uses full-panel GC16 `umode=1` only on idle/union cleanup.
- **Restore-pages popup:** `chrome112.sh` now adds
  `--hide-crash-restore-bubble` and resets `profile.exit_type` from `Crashed`
  to `Normal` in the profile Preferences before launch (Chromium is normally
  killed with SIGKILL on this X setup).

### 12.3.2 Video benchmark results

Test media: Bad Apple WebM, 616×462, **30 fps** VP8/Vorbis; `w=308` CSS at
DSF=2 = 616×462 physical; `w=616` CSS = 1232×924 physical. Chromium bench runs
used `bench.html` with `requestAnimationFrame`, `requestVideoFrameCallback` and
`getVideoPlaybackQuality` logging; panel update counts came from `eink_tune`
trace.

Current old-vs-new A2 comparison (15 s half-width clip):

| Setup | Panel/Chrome updates | A2 median interval | Chrome rAF / video frames (dropped) |
|---|---:|---:|---|
| Stock waveform, half-width A2 | 114 / 15.1 s = **7.55/s** | **142.9 ms** | 55 fps; 450 (18 dropped) |
| 7-frame zone-7 A2, half-width | 131 / 15.06 s = **8.70/s** | **107.9 ms** | ~48 fps; 443 (70 dropped) |
| DU (`1`), half-width | 83 DU / 15.0 s = **5.5/s** + 3 AUTO | ~237 ms mode | ~52 fps; 444 (32 dropped) |
| AUTO (no A2 override), half-width | 65 / 15.05 s = **4.32/s** | ~236 ms avg | ~53 fps; 444 (24 dropped) |
| A2 `CLEAN_EVERY=8`, half-width (zone 8 timing) | 108 A2 + 16 clean / 15 s = **8.26/s** | ~120 ms | ~51 fps; 435 (41 dropped) |
| Stock full-width A2 | 83 / 15.0 s = **5.53/s** | 156 ms median | ~9 fps; 439 (295 dropped) |

- Half-width video is panel-limited at A2; the 7-frame waveform increases
  panel update throughput ~15% in this run, while Chrome-side dropped frames
  vary run-to-run.
- Full-width video is **Chromium software-compositing/raster-limited** (~9 fps);
  changing panel waveform has little effect.
- The 9 fps clip (`BadApple_9fps_test.webm`) was slightly smoother but left the
  moving-edge ghosting essentially unchanged; stacked-fragment and waveform-mode
  findings are in section 12.3.1.
- With production cleanup, periodic `clean-nth` remains partial AUTO on the
  video rect every 24 fast frames; idle/union cleanup is full-panel GC16
  `umode=1` (details in section 12.2.2).

#### 12.3.2.1 Full-width Chromium profiling

Full-width baseline (`w=616` CSS at DSF=2 → 1232×924 physical):

| CPU over 5 s sample | Ticks | Approx. |
|---|---:|---:|
| Chromium `gpu-process` | 437 | ~87% of one core |
| Chromium renderer | 246 | ~49% of one core |
| Xorg | 18 | ~3.6% |
| awesome | 5 | ~1% |
| Total | ~700 ticks | ~1.4 cores of 4 |

So the full-width cost is Chromium software compositing (`gpu-process`) +
renderer, not Xorg/fbdev. No ShadowFB/conversion exists.

Other full-width experiments (rAF / notes):

| Experiment | Result |
|---|---|
| Baseline DSF=2, 618×824 window, CSS w=616 | 8.96–9.09 fps, gpu 437, renderer 246 |
| `image-rendering: pixelated` | 8.35 fps, gpu 467, renderer 297 — no gain |
| Canvas 616×462 (no VP8 decode) | 3.86 fps — not decode-bound |
| DSF=1, window 1236×1648, CSS w=1232 (same physical pixels) | **11.85 fps**, gpu 224, renderer 153 — DSF=2 adds ~2× compositing CPU, but UI is half physical size unless page zoom/CSS adjusted |
| DSF=1.5, window 824×1099, CSS w=821 | 9.33 fps, gpu 411, renderer 273 — no gain |
| `--num-raster-threads=4` + remove `--enable-low-end-device-mode` | 8.17 fps, gpu 393, renderer 236 — no rAF gain; reverted |
| `--single-process` | 9.26 fps, 791 CPU ticks total vs ~700 baseline — no gain |
| `--disable-frame-rate-limit` | rAF 28.9–30.2 fps, vdrop 5–28, but **panel video updates dropped to 2.39/s** vs 3.68/s baseline (IGL coalesced faster frames) — not useful for e-ink |
| Window resized above keyboard (618×622 CSS → 1236×1244 physical) | 8.14 fps, gpu 354, renderer 258 — no rAF gain for video |
| Move `chrome-profile` from chroot loop image to rootfs `/var/local` | launch→start +13.50 s vs +11.20 s baseline; no gain; reverted (profile stays inside the loop image) |

**Text scrolling** (3000-line page, full-screen auto-scroll): A2 rAF 0.69 fps
(31 fast updates/7.26 s); DU rAF 0.88 fps (18 fast updates/6.86 s). Full-screen
text scroll is Chromium paint-bound (~1.1–1.4 s/frame), not panel-bound.

**Split waveform test:** with `WAVE_MED=1`, `LARGE_AREA=400000`,
`WAVE_PARTIAL=6`: half-width video rect (284,592 px) used DU (`257→1`, rAF
34.2 fps) while large updates used A2 (`257→6`). Optional; default remains A2
for all ≥100k px.

## 12.4 Reference: config, ruled-out experiments and next steps

### 12.4.1 Ruled out / not adopted / staged

- **Xorg/fbdev copy or ShadowFB:** no ShadowFB, direct 8-bit Y8 mapping; Xorg +
  awesome <5% CPU. Patching `mtk_drv.so` or FBInk will not change browser
  refresh.
- **AUTO vs A2 area-scaling assumption:** panel waveform time is waveform-limited,
  not area-proportional; earlier rAF scaling with video area reflected Chromium
  paint, not panel time.
- **DU4:** ~905 ms; avoid.
- **`--disable-dev-shm-usage` removal / `/dev/shm`:** earlier test 8.7 vs 9.0
  fps, no gain.
- **DSF=1:** faster at same physical pixels (11.85 vs 9.09 fps) but makes UI
  text half-size; only usable if a UI-zoom/CSS-scale solution is designed.
  DSF=1.5 gives no gain.
- **Raster flags, single-process, frame-rate-limit, pixelated, window resize,
  profile move:** measured above; no adopted gain.
- **zram 1 GiB / stopping Bluetooth/audio daemons:** no memory pressure
  (512 MiB zram with ~12 kB idle swap use; ~358 MB MemAvailable idle) and no
  evidence these affect paint; not changed.
- **Spatial slicing / small-rect fast path:** ruled out for real content changes;
  the isolated probe shows A2 changed content takes ~143–149 ms at every size
  from 48×48 to full screen. 18–25 ms only occurs for unchanged/void updates.
  Disjoint updates can overlap in the kernel (see probe), but a single full-frame
  video update cannot beat the ~143 ms A2 floor by splitting.
- **Pipelining IGL waits for disjoint updates:** not implemented. The kernel
  overlaps disjoint sends (~158–170 ms for two vs ~2×143 ms serialized), but
  IGL's wait thread serializes them; a custom updater would be needed for that
  specific UI/compositor case. It does not raise single-rect full-frame rate.
  IGL itself has no poll/env tunable and is event-driven.
- **Aggressive waveform shortening:** 7-frame zone-7 A2 (~108–110 ms) is the
  browser profile and 8-frame (~121 ms) the KOReader profile; profiles are
  generated and reload-verified but not active in production yet. 6-frame A2
  and cold-zone active-pulse cuts were not adopted; see
  `docs/13-eink-panel-and-waveform.md` section 13.3 for profiles, stress data and
  rollback.
- **Temporal blending / perceptual smoothing:** not implemented or visually
  evaluated; needs a human viewing test and risks extra ghosting.
- **Background timer cleanup:** not implemented; cleanup runs on the next
  SEND/damage to avoid marker races with IGL. Browser-exit residue without a
  following damage update can remain until the next interaction/cleanup.

### 12.4.2 Current state and next steps

- **Production browser config:** `eink_tune.so` (md5
  `a2aaefed8031405774d21b05c65d638d`) with `EINK_TUNE_WAVE_PARTIAL=6`,
  `EINK_TUNE_MIN_AREA=100000`, `EINK_TUNE_IDLE_WAVE=2`,
  `EINK_TUNE_IDLE_FULL=1`, `EINK_TUNE_IDLE_UMODE=1`; `x.conf` md5
  `b153c2b52fb93bbabc61e32845d98d04`; `chrome112.sh` md5
  `2471b0d0221ce925fd6b762576fcf243` with restore-pages bubble fix and lazy
  browser image mount; `browser112.sh` md5
  `22ab3d8794b2cb8548eb7b06ffe34091`; `waveform_profile.sh` md5
  `7755c6f9d07958fd435ed64344e63cbf`. Scoped waveform profiles are wired:
  normal boot loads the KOReader profile, browser launch loads the browser
  profile before X/Chromium and restores KOReader on exit, and stock
  modes/fallback load the stock profile; raw `.wbf` files in
  `/var/local/waveform-profiles/` are preferred for fast boot reload with
  `/mnt/us` `.wbf`/`.bin.gz` fallback (see
  `docs/13-eink-panel-and-waveform.md` section 13.3.1).
- **Cleanup behavior:** active video periodic cleanup stays partial AUTO on the
  video rect every 24 fast frames; idle/union cleanup is one full-panel GC16
  `umode=1`, which clears paused-frame ghosting and tab-bar residue. Full-panel
  GC16 during active video is rejected (black flash every ~3 s, worse stacking).
- **Video artifact policy:** active A2 video has moving-edge ghosting
  independent of waveform length, refresh mode (A2/AUTO/DU) and 9 fps matching;
  DU removes stacked random-frame fragments but is slower. Static/paused frames
  are pixel-correct in the X framebuffer; residual ghosting is in the panel and
  cleared by idle full-panel GC16 `umode=1`.
- **Idle static page:** ~60 fps rAF loop, no panel refresh when nothing changes.
- **Small updating region 616×462:** Chromium loop ~37–55 fps; A2 panel refreshes
  ~7/s at stock ~143 ms, ~8.2/s with 8-frame zone-7 profile, ~9.2/s with 7-frame
  zone-7 profile; DU ~5/s; AUTO ~4/s depending on size. A tiny *changed* rect
  still takes the full waveform time; only unchanged/void updates return in
  ~25 ms.
- **Full-width video 1232×924 at DSF=2:** Chromium ~9–9.5 fps (software
  compositing/raster bound); DSF=1 reaches ~11.85 fps at same physical pixels
  but needs UI scaling work.
- **Next:** visual check of KOReader page turns with the 8-frame profile and
  zone 7↔8 temperature drift; optional background timer cleanup for browser-exit
  residue; clean temporary test files after verification.
- Source-level options open (require Chromium rebuild): Gray8/I420→Y direct
  video path, `use_thin_lto`/official build/PGO/`arm_use_thumb=false`; H.264/AAC
  MP4 requires `proprietary_codecs=true`/`ffmpeg_branding="Chrome"` (deferred).
- A2 is 1-bit monochrome; `EINK_TUNE_WAVE_PARTIAL=1` (DU) or `WAVE_MED=1` +
  `LARGE_AREA=400000` remain available for grayscale medium rects if desired.
- Test media: `/mnt/us/videos/BadApple_full_960x720_60fps_H264_AAC.mp4`,
  `BadApple_full_616x462_30fps_VP8_Vorbis.webm`, `player.html`, plus temporary
  `BadApple_9fps_test.webm`.
