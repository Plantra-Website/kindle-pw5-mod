# 12 — Chromium 112 browser performance and PW5 e-ink refresh

This is the current reference for browser/video performance on the PW5. It
captures the verified render/refresh path, measured results, what is implemented,
and what has already been ruled out. Update this file in place when new results
replace old ones.

## Hardware / software stack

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

## Verified rendering and refresh path

```
Chromium Y8 SHM damage
  -> Xorg mtk fbdev (direct /dev/fb0 mapping, no ShadowFB)
  -> XDamage
  -> awesome (XDamage signal -> ligl.display_damage_notify)
  -> liblab126IGL.so (update queue, marker/wait thread)
  -> ioctl(/dev/fb0, 0x4060462e MXCFB_SEND_UPDATE_MTK)
  -> hwtcon_v2 (MediaTek hwtcon, not MXC EPDC)
  -> e-ink panel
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

## Implemented optimization: `browser112/eink_tune.c`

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

## Measured panel timing

All with `update_flags` cleared. `SEND` submit time is typically 0.1–5 ms
(worst observed ~22 ms); the wait is waveform completion.

### Isolated `/dev/fb0` probe (no X/IGL) — current kernel floor

A standalone static ARM binary submits `MXCFB_SEND_UPDATE_MTK` directly and
waits on `WAIT_FOR_ANY_UPDATE_COMPLETE`. It was run with KOReader/X stopped,
`update_flags = 0x80000000`, update scheme 1 (queue) or 2 (queue+merge), and
framebuffer pixels changed between updates so each update is a real transition.

| Waveform (partial, `umode=0`) | Changed content completion | Notes |
|---|---:|---|
| A2 (`6`) | **142.6–149.1 ms for every size 48×48 … 1236×1648** | 1-bit; `FORCE_MONOCHROME` (0x2). True waveform floor; no small-rect shortcut |
| A2, same content repeated | **24.6 ms** (first changed was 143.2 ms) | driver treats unchanged update as a fast void/no-op; this is not a real 40–50 fps waveform |
| AUTO (`257`) | **237 ms** (48×48, 96×74); **331–334 ms** (616×462, 1236×1648) | small rect gets shorter AUTO waveform, large uses longer |
| DU (`1`) | **237 ms** for 48×48, 616×462, and full screen | grayscale; area-independent |
| DU4 (`7`) | ~905 ms | unexpectedly slow; avoid |
| full GC16 flash (1236×1648) | ~365–426 ms | observed range |

- A2 completion is **not area-dependent** in the real-change case. Earlier
  IGL-trace values like 18–25 ms for 96×74 updates were void/no-content-change
  updates (the driver returns those quickly), not evidence of a 40–50 fps
  small-rect ceiling. A tiny *changed* A2 rect still takes ~143 ms.
- Panel update rate for real changed content is roughly `1 / waveform_duration`
  (~7 Hz for ~143 ms A2; ~4.2 Hz for ~237 ms DU/small-AUTO; ~3 Hz for ~332 ms
  large-AUTO). Earlier 113–115 ms A2 values at lower temperature/other runs
  correspond to ~8.7 Hz; temperature/waveform timing varies the floor.
- **Concurrent disjoint updates:** two changed 300×300 updates at opposite
  corners submitted back-to-back both completed at **158–170 ms** (scheme 1 and
  scheme 2 both; vs ~2×143 ms if serialized), while one merged 1200×1500
  bounding rect took **149–152 ms**. The kernel accepts a second SEND while the
  first is active and overlaps disjoint regions in one waveform window. This
  does not make a single full-frame video update faster than ~143 ms, but it
  means IGL's one-in-flight wait is an architectural limitation for disjoint
  regions; a custom updater could batch them.
- **Overlapping/preemption probe (same 300×300 rect, changed content):**
  - scheme 2 (QUEUE_AND_MERGE), back-to-back A2→A2: both markers reported at
    ~143 ms — the driver merged/collapsed them into one waveform window, not
    two refreshes.
  - scheme 2, second A2 sent 70 ms after the first: marker 1 at ~142 ms,
    marker 2 at ~366 ms; no preemption/replacement. A2→DU at 70 ms behaved the
    same (~142 ms / ~367 ms).
  - scheme 1, back-to-back A2→A2: both markers at ~26 ms (collapsed/void-like;
    not a real 26 ms transition). At 70 ms delay: ~145 ms / ~368 ms.
  - Conclusion: an active A2 waveform is not preempted by a later overlapping
    SEND; overlapping updates queue (or merge if identical and simultaneous).
    Only disjoint regions overlap. Breaking the ~143 ms floor would require
    changing the waveform LUT/panel drive, not ioctl sequencing.
- `rAF` is the page/JS loop rate, **not** the panel refresh rate.

### Kernel / procfs debug-knob audit (read-only)

- `/proc/eink/waveform/human_version` reports
  `400_B158_HLD801_ED068KC5C6_TC`; `/proc/hwtcon/temp` reported
  `temp:21 temp_zone:7`.
- `/proc/hwtcon/` exposes `cmd`, `error`, `fiti`, `lut_info`, `record`,
  `reserved_buf`, `temp` (root-only). `lut_info`/`record`/`fiti` read as
  `(null)` at normal log level; `error` holds buffer-layout diagnostics
  (`fb`, `img`, `temp img`, `wb`, waveform buffers); `cmd` accepts the waveform
  reload path (`echo reload [waveform_path] > /proc/hwtcon/cmd`).
- Module parameters: `waveform_path=/mnt/wfm/waveform_to_use/...` and
  `enable_debug_img_buffer=N`. No phase-duration/timing/overdrive parameter is
  exposed.
- `hwtcon_v2.ko` has internal `debug_*` test symbols (register poke, checksum,
  LUT TCON test, collision simulation, etc.) and an `update_flags` low-byte
  branch (`auto_waveform_replacement`), but no writable sysfs/procfs knob for
  waveform phase length was found.
- The active `400_B158_HLD801_ED068KC5C6_TC.bin.gz` blob (148,507 bytes gzip,
  1,702,336 bytes uncompressed) was copied **read-only** from
  `/mnt/wfm/waveform_to_use/` on `/dev/mmcblk0p2` (4 MB vfat). `/mnt/wfm` was
  then unmounted. `/data/init_bin/wf_lut.gz` is a generic `400_B010...` LUT,
  not the active panel blob.
- Only `/dev/fb0` SEND/WAIT ioctls and `/proc/hwtcon/cmd` waveform reloads were
  used; final full GC16 refresh was issued after stress updates.

### Waveform file format and custom-frame experiment

Parsed from `hwtcon_v2.ko` (`wf_lut_waveform_table_init` /
`wf_lut_get_waveform_len`) and the real `400_B158...` blob:

- `0x0000–0x00BF`: header (name + metadata)
- `0x00C0–0x08BF`: 32 temp zones × 16 slots × 4-byte big-endian data offsets
- `0x08C0–0x10BF`: 32 × 16 × 4-byte length entries (first 3 bytes big-endian,
  fourth pad). The length is the **frame/phase count**, not bytes.
- `0x10C0+`: waveform data blocks, **256 bytes per frame** (16×16 transition
  LUT). For temp zone 7: A2 = slot 6, 10 frames (~143–145 ms); P2SW = slot 13,
  10 frames (~143 ms); DU = slot 1, 18 frames (~237 ms); GC16 = slot 2,
  34 frames (~426 ms); INIT = slot 0, 83 frames (~1 s).
- A2 temp zone 7 frame contents: frames 0–8 are identical active drive frames
  (the 16×16 LUT is 250 zeros, three 1s and three 32s); frame 9 is an all-zero
  hold frame. So 10→9 removes only the trailing zero phase (no pigment-drive
  change), while 10→8 / 10→7 remove one/two active drive pulses (8 or 7 of the
  original 9).
- A2 active-pulse counts vary strongly by temperature zone (each slot has one
  trailing zero hold frame): zone 0 = 27 active/28 frames, zone 5 = 13/14,
  zone 6 = 11/12, **zone 7 = 9/10**, **zone 8+ = 7/8** (GC16 likewise drops
  from 34 frames in zone 7 to 29 in zone 8). So 7-frame zone 7 matches the
  warmer zones' stock 7 active pulses (without the zero hold); colder zones
  must not be shortened blindly.
- The 16-slot association table in kernel rodata maps modes to slots; modes
  14–17 are unmapped (`-EBADF`), and some unmapped/unloaded modes fall back to
  slot 0 (~1 s).

Safe validation steps performed (original waveform was restored after each
test; no on-disk `/mnt/wfm` blob was modified):

1. Reloaded the unchanged `400_B158...bin.gz` copy from `/mnt/us` via
   `echo "reload <path>" > /proc/hwtcon/cmd`; kernel logged
   `reload waveform file ... done`; A2/P2SW timings unchanged.
2. Built-in waveform ID sweep (changed 300×300 update, one rep, temp zone 7):
   INIT 0 ~1001 ms; DU 1 ~239 ms; GC16 2 ~428 ms; GL16 3 ~331 ms;
   GLR16 4 ~334 ms; GLD16 5 ~1009 ms; **A2 6 ~145 ms**; DU4 7 ~1004 ms;
   GCK16 8 ~1002 ms; GLKW16 9 ~1004 ms; GC16_PARTIAL 10 ~427 ms;
   GCK16_PARTIAL 11 ~1003 ms; DUNM 12 ~1002 ms; **P2SW 13 ~144 ms**;
   GCC16/GLRC16/GCCK16/GLRCK16 14–17 `r=-9` (unmapped/rejected);
   AUTO 257 ~237 ms. A2 and P2SW are the fastest built-in modes; none faster.
3. **P2SW custom frame count 10→9 (temp zone 7 only):** reloaded a modified
   gzip copy; P2SW duration dropped **143.95 → 132.43 ms** (~8% faster);
   A2/GC16/AUTO unchanged. Reloaded original afterwards.
4. **A2 custom frame count 10→9 (temp zone 7 only):** reloaded a modified
   copy; A2 duration dropped **143.79 → 131.34 ms** (~9% faster, ~7.6 Hz
   theoretical); final GC16 ~425 ms; reloaded original afterwards and verified
   `human_version` and A2 back to ~143 ms.
5. **A2 custom frame count 10→8 (temp zone 7 only):** after visual check of the
   9-frame test was clean, reloaded an 8-frame copy; A2 duration dropped to
   **121.3–122.4 ms** (~14% faster than 10 frames, ~8.2 Hz theoretical); DU/GC16/
   AUTO/P2SW unchanged; final GC16 ~426 ms; original reloaded afterwards and
   verified. The white-page check after this test showed no significant
   ghosting.
6. **A2 custom frame count 10→7 (temp zone 7 only):** after the 8-frame
   white-page check was clean, reloaded a 7-frame copy; A2 duration dropped to
   **108.5 ms** (~25% faster than 10 frames, ~9.2 Hz theoretical); DU/GC16/AUTO/
   P2SW unchanged; final GC16 ~428 ms; original reloaded afterwards. The
   white-page check was visually clean.
7. **A2 7-frame 1-minute stress test (temp zone 7 only):** with the 7-frame
   waveform loaded, `eink_stress` ran continuous full-screen changed updates:
   alternating 16×16 checkerboard (every pixel transitions each frame), 23 A2
   frames followed by one full-screen AUTO cleanup (wave 257), matching the
   production `eink_tune` 24-frame pattern. Result: **427 A2 updates + 18 AUTO
   cleanups in 60 s**, 0 timeouts, 0 send failures; A2 107.2–113.3 ms
   (avg 108.7 ms), AUTO cleanup 331–334 ms. Original waveform reloaded
   immediately afterwards; final white-page GC16 ~425 ms. Visual check showed
   **minor burn-in** (faint residual image) on the white page. Two additional
   full-screen GC16 white refreshes cleared it completely. This was temporary
   image retention rather than permanent damage.
8. **A2 7-frame 2-minute stress test (temp zone 7 only):** reran the same
   stress pattern for 120 s: **842 A2 updates + 36 AUTO cleanups**, 0 timeouts,
   0 send failures; A2 107.5–113.3 ms (avg 110.2 ms), AUTO cleanup
   331.8–336.6 ms (avg 333.8 ms). Original waveform reloaded at +122 s with no
   `hwtcon` errors, followed by four full-screen GC16 white refreshes total
   (two from the test script, one verification pass, one extra pass on request).
   Visual check after the extra refresh was clean.
9. **A2 7-frame 5-minute stress test (temp zone 7 only):** same stress pattern
   for 300 s: **2101 A2 updates + 91 AUTO cleanups**, 0 timeouts, 0 send
   failures; A2 107.2–117.6 ms (avg 110.3 ms), AUTO cleanup 330.9–336.9 ms
   (avg 333.9 ms). Original waveform reloaded at 17:41:21; two full-screen GC16
   white refreshes (~425 ms each) ran from the test script, then two additional
   visible GC16 white flashes (~425 ms each) were issued on request. With four
   GC16 passes total, the user confirmed the white page was clear.
10. **A2 7-frame 5-minute smart-cleanup test (temp zone 7 only):** same
    full-screen stress workload plus proposed cleanup policy: keep the 23 A2 +
    1 AUTO pattern, add a **double GC16 pair every 500 A2 frames** (2 passes,
    `wave=2 update_mode=1 flags=0`, full screen) and an **idle double GC16**
    after 600 ms idle at burst end. GC16 was stock from the modified blob.
    Result: **2197 A2 updates + 92 AUTO cleanups**, **4 periodic GC16 pairs +
    1 idle pair = 10 GC16 passes** (426–430 ms each, avg 428.2 ms), 0 timeouts,
    0 send failures; A2 avg 110.1 ms (107.4–115.9 ms), AUTO cleanup avg
    333.6 ms. Original waveform reloaded at 17:59:21, then **one** final
    full-screen GC16 white refresh (~425 ms). Visual check showed **very minor
    burn-in**, much less than the baseline 5-minute run (which needed four GC16
    passes to look clean). One extra full-screen GC16 white refresh cleared it
    completely.
11. **A2 7-frame 5-minute smart-cleanup 250-A2-interval test:** same harness
    with `300 250 600` (periodic double-GC16 every 250 A2 frames). Result:
    **2113 A2 updates + 84 AUTO cleanups**, **8 periodic GC16 pairs + 1 idle
    pair = 18 GC16 passes**, 0 timeouts, 0 send failures. **Thermal confound:**
    the panel warmed from temp 22/zone 7 to temp 25/zone 8 mid-run; GC16 passes
    were ~428–431 ms in zone 7 and ~367–371 ms in zone 8 (avg 402.3 ms), AUTO
    cleanup avg 319.8 ms, A2 avg 115.3 ms (range 107.3–124.7 ms). Because the
    modified blob only shortens zone 7, zone 8 reverted to its stock A2 slot
    (8 frames = 7 active + 1 zero) — active drive pulses stayed 7 in both zones,
    but frame timing and GC16 length changed, so this was not a pure
    constant-zone A/B. Original waveform reloaded at 18:07:13; one final
    white-page GC16 was 366.4 ms (zone 8 timing). Visual check showed more
    faint retention than the 500-A2 run; two extra zone-7 GC16 white passes
    (~426 ms each, temp 23/zone 7) were needed before the user judged the page
    clean. So this run did not meet the strict one-final-pass criterion and is
    confounded by thermal zone drift; 250 is not confirmed better than 500.

Test procedure for visual checks: after each waveform probe/stress stage, stop
KOReader (do not let it redraw), keep the original waveform loaded, and run
`/mnt/us/eink_white` (static helper: fills the framebuffer white and issues a
full GC16 refresh, ~425 ms) so the panel is a uniform white page for inspecting
ghosting/banding. Restart KOReader with `/sbin/start koreader` after inspection.

Stress stages: 1, 2, 5 and 10 minutes of continuous full-screen A2 updates with
a 24-frame AUTO cleanup pattern, each followed by original-waveform reload,
white-page GC16 and visual check. The 1-minute stage produced minor temporary
burn-in that cleared after two extra GC16 refreshes; the 2-minute stage was
clean after four GC16 refreshes total; the 5-minute stage (2101 A2 updates,
0 timeouts) was also clean after four GC16 refreshes total. The smart-cleanup
5-minute retest completed with 0 timeouts and left a white page after one final
GC16; visual check showed very minor retention (much less than baseline) and
one extra GC16 white refresh cleared it completely. The 250-A2 interval retest
also completed with 0 timeouts but crossed from temp zone 7 to zone 8 mid-run;
it needed two extra zone-7 white passes before looking clean, so 250 is not
confirmed better than 500. The 10-minute stage is optional/not yet run.
The stress pattern (every pixel transitioning on every frame) is far harsher
than normal browser/text use; if retention grows with duration rather than
clearing after recovery refreshes, stop and do not promote 7 frames.

Safety caveats for custom waveform frames: shortening A2 removes active drive
pulses after 9 frames and can leave incomplete pigment migration, ghosting, DC
imbalance or retention. The 10→9/10→8/10→7 white-page checks were visually
clean; the 7-frame baseline 1/2/5-minute stages were clean after extra GC16
refreshes; the 250-A2 smart-cleanup retest (which drifted through temp zone 8)
needed two extra zone-7 GC16 passes before looking clean. Tests touched temp
zone 7 (and, via temperature drift during a run, stock zone 8 timing); the
modified waveform is **not
active** in normal use. Do not mirror the 7-frame count to colder zones without
testing them (viscosity/retention risk); pushing to 6 frames, applying across
all temp zones, and integrating with `eink_tune` (with easy rollback to the
original blob) wait for the smart-cleanup check and further staged tests.

### Scoped waveform profiles for final integration

Profiles generated from the real `400_B158` blob with
`browser112/make_waveform_profiles.py` (the vendor `.wbf` blob itself is never
committed to the repo; only frame-count bytes are edited, data blocks are
unchanged):

- **`/mnt/us/browser112/400_B158_browser.bin.gz`** (md5
  `4ce3349d74cdfec68896a662bacef844`): A2 only.
  - zone 7 A2: 10→7 frames (7 active pulses, no zero hold, ~108–110 ms)
  - zones 8+ A2: 8→7 frames (remove trailing zero hold; active stays 7)
  - colder zones A2: remove trailing zero hold only (active pulses unchanged)
  - all other modes/zones unchanged (GC16 cleanup remains stock)
- **`/mnt/us/browser112/400_B158_koreader.bin.gz`** (md5
  `357285fbf7a01c13a33e545c7db7de2a`):
  - zone 7 A2: 10→8 frames (8 active pulses, no zero hold, ~121 ms)
  - zones 8+ A2: 8→7 (zero-hold trim only; 7 active); colder zones A2:
    zero-hold trim only (active pulses unchanged)
  - trailing zero-hold trim on normal modes DU, GC16, GL16, GLR16, GCK16,
    GLKW16, GC16_PARTIAL, GCK16_PARTIAL, DUNM in all populated zones
    (e.g. zone 7 GC16 34→33, DU 18→17); INIT, P2SW and placeholder slots left
    stock.
- **`/mnt/us/browser112/400_B158_stock.bin.gz`** (md5
  `9d31c37a4cf7bb355f497b0a480fddf3`): unmodified original copy for rollback.

8-frame zone-7 stress result (1 minute, same full-screen checkerboard, 23 A2 +
1 AUTO cleanup pattern): **393 A2 + 17 AUTO cleanups**, 0 timeouts; A2 avg
**120.99 ms** (118.95–124.09 ms). The single final GC16 left only an extremely
minor squint-level trace that cleared with one extra GC16, versus 7-frame
needing two extra passes. (Started temp 23/zone 7 and warmed to 25/zone 8; late
setup used stock zone-8 timing.) 8-frame therefore looks suitable for the
KOReader profile without needing smart cleanup hooks in normal reading use.

All three files were uploaded to `/mnt/us/browser112/` and each reload command
was accepted (`reload waveform file ... done`); production remains on the stock
waveform until the boot/browser profile-switching lifecycle is wired and
tested.

## Browser video artifact diagnosis and cleanup policy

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

## Video benchmark results

Source: full 3:39 Bad Apple; test clip badapple WebM, 616×462, 60 fps VP8/Vorbis.
`w=308` CSS at DSF=2 = 616×462 physical; `w=616` CSS = 1232×924 physical.

| Setup | Video updates | rAF | Decoder |
|---|---:|---:|---:|
| flags stuck=1, half-width, AUTO | 1 / 10 s (6 total SENDs) | 32.5 fps | 458 / 234 dropped |
| flags=0, half-width, AUTO | 42 / 9.26 s (4.5/s) | 43.8 fps | 516 / 174 |
| flags=0, half-width, A2 | 104 / 11.12 s (9.4/s) | 36.9–40.5 fps | ~500–523 / ~215–228 |
| flags=0, half-width, DU | 58 / 9.46 s (6.1/s) | 36.9 fps | 483 / 197 |
| flags=0, half-width, DU4 | 10 / 10.24 s (1.0/s) | 37.1 fps | 457 / 157 |
| flags=0, full-width, A2 | 37–48 / ~10 s (varying) | 9.0–9.5 fps | 490–500 / ~309–371 dropped |
| flags=0, idle page | no video updates | 56–61 fps | — |

With cleanup enabled, burst rate is slightly lower (a 330 ms AUTO frame every 24
fast frames), roughly ~8.1 panel updates/s in steady state, in exchange for
grayscale snap-back and less A2 ghosting.

Half-width video is panel-limited at A2 (~9 updates/s) while Chromium can loop
at ~37–44 fps. Full-width is **Chromium software-compositing/raster-limited**
at ~9 fps; changing panel waveform has little effect on full-width rAF.

### Full-width Chromium profiling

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
| Move `chrome-profile` from loop image to rootfs `/var/local` | launch→start +13.50 s vs +11.20 s baseline; no gain; reverted |

**Text scrolling** (3000-line page, full-screen auto-scroll): A2 rAF 0.69 fps
(31 fast updates/7.26 s); DU rAF 0.88 fps (18 fast updates/6.86 s). Full-screen
text scroll is Chromium paint-bound (~1.1–1.4 s/frame), not panel-bound.

**Split waveform test:** with `WAVE_MED=1`, `LARGE_AREA=400000`,
`WAVE_PARTIAL=6`: half-width video rect (284,592 px) used DU (`257->1`, rAF
34.2 fps) while large updates used A2 (`257->6`). Optional; default remains A2
for all ≥100k px.

## Ruled out / not adopted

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
- **Custom waveform LUT / shortened drive phases:** validated for one frame
  (A2 10→9 frames gives 131 ms; P2SW 10→9 gives 132 ms) via a reloaded gzip
  copy; not active in production. The active on-disk `/mnt/wfm` blob was never
  modified and original reload was verified. Truncating frames risks
  incomplete pigment migration, ghosting, DC imbalance and retention; only
  temp zone 7 was tested. Short-burst checks and 1/2-minute stress checks
  cleared visually after extra GC16 refreshes, but temporary retention is real
  under extreme full-screen stress and should be managed with cleanup passes.
- **Temporal blending / perceptual smoothing:** not implemented or visually
  evaluated; needs a human viewing test and risks extra ghosting.
- **Background timer cleanup:** not implemented; cleanup runs on the next
  SEND/damage to avoid marker races with IGL.

## Current expectations and next steps

- Idle/static page: ~60 fps rAF loop, no panel refresh when nothing changes.
- Small updating region 616×462: Chromium loop ~37–44 fps; with A2 panel refreshes
  ~6.5–7 times/s at the current ~143 ms floor (~8.5–9/s at earlier ~115 ms
  measurements); with DU ~4.2/s; with AUTO ~3/s depending on size. A tiny
  *changed* rect still takes ~143 ms; only unchanged/void updates return in
  ~25 ms.
- Full-width video 1232×924 at DSF=2: Chromium ~9–9.5 fps (software
  compositing/raster bound); panel A2 ~4–5 updates/s in those runs; DSF=1
  reaches ~11.85 fps at same physical pixels but needs UI scaling work.
- **Video artifact policy:** active A2 video has moving-edge ghosting that is
  independent of waveform length, refresh mode (A2/AUTO/DU) and 9 fps matching;
  DU removes stacked random-frame fragments but is slower. Full-panel GC16
  (`umode=1`) on idle/union clears paused-frame and tab-bar residue; no
  background timer yet, so exit/stop residue without a following damage update
  may still remain until the next interaction or cleanup.
- Source-level options still open (require Chromium rebuild): Gray8/I420→Y
  direct video path, `use_thin_lto`/official build/PGO/`arm_use_thumb=false`.
- H.264/AAC MP4 support requires rebuild with `proprietary_codecs=true`,
  `ffmpeg_branding="Chrome"` (not done; test video is WebM VP8/Vorbis).
- A2 is 1-bit monochrome; use `EINK_TUNE_WAVE_PARTIAL=1` (DU) or
  `EINK_TUNE_WAVE_MED=1` + `EINK_TUNE_LARGE_AREA=400000` for grayscale medium
  rects if A2 looks too harsh.
- Test media lives at `/mnt/us/videos/`:
  `BadApple_full_960x720_60fps_H264_AAC.mp4`,
  `BadApple_full_616x462_30fps_VP8_Vorbis.webm`, and `player.html`.
  Temporary 9 fps test clip: `BadApple_9fps_test.webm`.
- Scoped waveform profiles generated and reload-tested on device:
  `400_B158_browser.bin.gz` (7-frame zone-7 A2), `400_B158_koreader.bin.gz`
  (8-frame zone-7 A2 + mild zero-hold trims), `400_B158_stock.bin.gz` fallback;
  generator `browser112/make_waveform_profiles.py`. Not yet wired into
  boot/`browser112.sh` lifecycle; production still stock.
- Custom waveform experiments: A2 10→9 (~131 ms), 10→8 (~122 ms) and 10→7
  (~108 ms) short-burst checks were visually clean. Baseline 7-frame 1/2/5-min
  stress tests showed temporary retention clearing with extra GC16 passes; the
  5-min smart-cleanup retest (double GC16 every 500 A2 frames + idle double
  GC16) completed with 2197 A2 updates, 10 GC16 passes, 0 timeouts, original
  waveform restored and one final white GC16; it left only very minor retention
  versus baseline (which needed four GC16 passes), and one extra GC16 white pass
  cleared it completely. The 250-A2 interval retest completed (2113 A2, 18
  GC16 passes, 0 timeouts) but crossed temp zones 7→8 mid-run, so its result
  needs care and it did not beat 500 cleanly (needed two extra zone-7 white
  passes vs one for 500). Keep 500 as the working cleanup interval rather than
  locking 250 in; optionally do one controlled zone 7+8 rerun if needed. Next:
  validate 6 frames (short → 1 min → 2 min) with the 500 policy — note zone 8
  drift would otherwise fall back to its stock 7-active-pulse A2, so a 6-frame
  test blob must include zone 8 (8→6 removes zero hold + one active pulse) or
  conditions must stay in zone 7. Only warmer temp zones after checking their
  layouts; do not blindly copy zone 7 to colder zones. Cleanup integration
  should fit `eink_tune`'s existing timer/streak state; full-update GC16 flashes
  are more visible than AUTO 257 in real use.
