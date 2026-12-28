# 13 — E-ink panel, hwtcon refresh and waveform optimization

**In plain English:** Explains how the e-ink panel refreshes, how fast each refresh mode is, and how the vendor waveform file was analyzed and copied into safer/optimized browser and KOReader profiles. These changes are independent of Chromium.

**Risk:** medium — custom waveform profiles alter panel drive timing; scoped profiles are active through `waveform_profile.sh`, the stock copy and `/mnt/wfm` original remain untouched, and failures fall back to stock.

## In this document
- **13.1** Summary and hardware stack — panel and refresh chain
- **13.2** Panel timing and isolated probe — measured mode durations and concurrency
- **13.3** Waveform format, stress and profiles — frame layout, retention tests, staged profiles
- **13.4** Reference — procfs audit and panel cleanup findings

## 13.1 Summary and hardware stack

This is the current reference for PW5 panel refresh behavior and the
browser-independent e-ink/waveform work. Browser-specific rendering, the
`eink_tune` shim and cleanup policy live in `docs/12-browser-performance.md`
sections 12.2 and 12.3.1.

### 13.1.1 Hardware display stack

- Panel: 1236×1648 e-ink, 8 bpp `StaticGray`/Y8 framebuffer (stride 1248).
- Refresh chain: `ioctl(/dev/fb0, 0x4060462e MXCFB_SEND_UPDATE_MTK)` →
  `hwtcon_v2` → panel. `lxinit` uses update scheme 2 (queue and merge).
- Waveform data comes from `400_B158_HLD801_ED068KC5C6_TC.bin.gz` on
  `/mnt/wfm` (never modified); runtime reload is accepted via
  `echo "reload <path>" > /proc/hwtcon/cmd`.
- Temperature zone changes with panel temperature (`/proc/hwtcon/temp`):
  zone 7 around 22–23 °C, zone 8 around 24–25 °C. Zone changes alter active
  pulse counts and waveform durations, so stress/probe runs must record
  start/end temperature zones.

## 13.2 Panel timing and isolated probe

### 13.2.1 Isolated `/dev/fb0` probe (no X/IGL) — current kernel floor

A standalone static ARM binary submits `MXCFB_SEND_UPDATE_MTK` directly and
waits on `WAIT_FOR_ANY_UPDATE_COMPLETE`. It was run with KOReader/X stopped,
`update_flags = 0x80000000`, update scheme 1 (queue) or 2 (queue+merge), and
framebuffer pixels changed between updates so each update is a real transition.
All measurements below were taken with `update_flags` cleared; `SEND` submit
time is typically 0.1–5 ms (worst observed ~22 ms), and the wait is waveform
completion.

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

## 13.3 Waveform format, timing, stress results and scoped profiles

Parsed from `hwtcon_v2.ko` (`wf_lut_waveform_table_init` /
`wf_lut_get_waveform_len`) and the real `400_B158_HLD801_ED068KC5C6_TC` blob:

- `0x0000–0x00BF`: header (name + metadata)
- `0x00C0–0x08BF`: 32 temp zones × 16 slots × 4-byte big-endian data offsets
- `0x08C0–0x10BF`: 32 × 16 × 4-byte length entries (first 3 bytes big-endian,
  fourth pad). The length is the **frame/phase count**, not bytes.
- `0x10C0+`: waveform data blocks, **256 bytes per frame** (16×16 transition
  LUT). Normal modes end with trailing all-zero hold frames; slots 5/7 are
  single-zero placeholders, P2SW (`13`) has multiple trailing zeros, and zones
  20–31 are empty.
- Populated zones use fewer frames as temperature rises. Zone 7 (temp ~22–23 °C,
  `temp_zone:7`): A2 = slot 6, 10 frames = 9 active + 1 zero hold; DU = slot 1,
  18 = 17+1; GC16 = slot 2, 34 = 33+1; GL16/GLR16 = 26 = 25+1; INIT = 83 = 81+2;
  DUNM = 20 = 19+1; P2SW = 10. Zone 8+ (temp ~24–25 °C, `temp_zone:8`): A2 = 8
  frames = 7 active + 1 zero hold; GC16 = 29 frames; DU = 16. Cold zones have
  many more active pulses (zone 6: 11 active; zone 0: 27 active).
- A2 zone-7 frames 0–8 are identical active drive frames (16×16 LUT = 250 zeros,
  three 1s and three 32s); frame 9 is all-zero. So 10→9 removes only the trailing
  zero phase (no drive change), while 10→8 / 10→7 remove one/two active pulses.
- Waveform reloads use `echo "reload <path>" > /proc/hwtcon/cmd`; reload is
  accepted and logged by the kernel (`reload waveform file ... done`).

Measured zone-7 A2 timing for changed/full-screen updates:

| A2 profile | Active drive pulses | Duration | Theoretical rate |
|---|---:|---:|---:|
| Stock 10-frame | 9 | ~143.8 ms | ~7.0 Hz |
| 9-frame | 9 (zero hold removed) | ~131.3 ms | ~7.6 Hz |
| **8-frame (KOReader profile)** | **8** | **~121–122 ms** | **~8.2 Hz** |
| **7-frame (browser profile)** | **7** | **~108.5–110 ms** | **~9.1–9.2 Hz** |

P2SW (`13`) is ~143–144 ms; DU (`1`) ~237 ms; GC16 (`2`) ~425 ms zone 7 /
~366 ms zone 8; AUTO (`257`) ~237 ms small / ~331–334 ms large; no built-in
mode is faster than A2.

Stress testing (isolated `/dev/fb0`, full-screen alternating checkerboard,
23 A2 updates + 1 AUTO cleanup per 24-frame cycle, all 0 timeouts/send failures):

- **7-frame:** 1 min = 427 A2 (avg 108.7 ms); 2 min = 842 A2 (avg 110.2 ms);
  5 min = 2101 A2 (avg 110.3 ms). Temporary retention appeared under this extreme
  pattern and always cleared with extra GC16 passes (1-min needed two extra;
  2/5-min were clean after four GC16 white passes total). Smart-cleanup runs
  with double-GC16 every 500 A2 + idle double-GC16 reduced retention to very
  minor; 250-A2 interval was confounded by temp zone 7→8 drift and was not
  confirmed better than 500. Full-panel GC16 every 24 during active video was
  rejected separately (black flashes and worse stacking).
- **8-frame:** 1 min = 393 A2 (avg 120.99 ms, range 118.95–124.09 ms) + 17 AUTO
  cleanups. The single final GC16 left only a squint-level trace that cleared
  with one extra GC16, much gentler than 7-frame. 8-frame is therefore the
  KOReader candidate and is not expected to need smart cleanup hooks in normal
  reading use. (Started temp 23/zone 7, warmed to 25/zone 8 during the run.)

Scoped profiles generated with `browser112/make_waveform_profiles.py` from the
real blob (only frame-count bytes edited; vendor `.wbf` is not committed):

- **`/mnt/us/browser112/400_B158_browser.bin.gz`** (md5
  `4ce3349d74cdfec68896a662bacef844`): A2 only — zone 7 10→7 (7 active, no zero
  hold); zones 8+ 8→7 (zero-hold trim, active stays 7); colder zones zero-hold
  trim only (active unchanged); all other modes stock.
- **`/mnt/us/browser112/400_B158_koreader.bin.gz`** (md5
  `357285fbf7a01c13a33e545c7db7de2a`): zone 7 A2 10→8 (8 active, no zero);
  zones 8+ A2 zero-hold trim (7 active); colder zones A2 zero-hold trim only;
  plus trailing zero-hold trim on DU, GC16, GL16, GLR16, GCK16, GLKW16,
  GC16_PARTIAL, GCK16_PARTIAL, DUNM across populated zones (e.g. zone 7 GC16
  34→33, DU 18→17). INIT, P2SW and placeholder slots stay stock.
- **`/mnt/us/browser112/400_B158_stock.bin.gz`** (md5
  `9d31c37a4cf7bb355f497b0a480fddf3`): unmodified original for rollback.

All three files are uploaded and each reload was accepted (`reload waveform file
... done`). They are wired into the boot/browser lifecycle through
`/mnt/us/browser112/waveform_profile.sh` (see section 13.3.1). The original
`/mnt/wfm` blob is untouched; the helper always falls back to the stock copy if
a requested profile is missing or reload fails.

Test procedure for visual checks: after a waveform probe/stress stage, stop
KOReader (do not let it redraw), keep the original waveform loaded, and run
`/mnt/us/eink_white` (static helper: fills the framebuffer white and issues a
full GC16 refresh, ~425 ms zone 7 / ~366 ms zone 8) so the panel is uniform
white for inspecting ghosting/banding. Restart KOReader with
`/sbin/start koreader` after inspection.

### 13.3.1 Profile lifecycle and fallback

- **Helper:** `/mnt/us/browser112/waveform_profile.sh browser|koreader|stock`
  writes `reload <path>` to `/proc/hwtcon/cmd`, logs to
  `/mnt/us/koreader-boot.log` (`waveform: ...`), prefers the raw `.wbf` cache in
  `/var/local/waveform-profiles/` (fast local-ext3 reload), then falls back to
  `/mnt/us/browser112/*.wbf` and `*.bin.gz`, and reloads stock if the requested
  profile is missing or reload fails.
- **Boot:** normal boot loads the KOReader profile after preflight passes and
  before launching `koreader.sh`. `stock_mode()`, `resume_stock_inplace()`, and
  `bootguard.conf` load the stock profile before starting stock X.
- **Browser:** `browser112.sh` loads the browser profile before starting
  X/chromium; its exit trap stops X, restores 8 bpp, reloads the KOReader
  profile, and restarts KOReader.

Verified on device (2026-12-27, temp 26 °C / zone 8): boot loads KOReader
(`dmesg` reload confirmed); browser launch loads browser before X/Chromium and
exit restores KOReader; missing browser profile falls back to stock and logs it;
one-shot `boot-stock` loads stock for the Amazon UI and a normal reboot returns
to KOReader with the KOReader profile. Still do a quick visual KOReader page-turn
check and a zone 7↔8 temperature-drift check when the panel is cooler.

Safety caveats: shortening A2 removes active drive pulses in zone 7 (10→8/7) and
can leave incomplete pigment migration, ghosting, DC imbalance or retention;
colder zones must keep their active pulse counts. The on-disk `/mnt/wfm` blob is
untouched and the original/stock copy is available for rollback. 6-frame A2 cuts
3 of 9 active pulses and was not tested/adopted.

## 13.4 Reference: procfs audit, cleanup findings and safety

### 13.4.1 Kernel / procfs debug-knob audit (read-only)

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

### 13.4.2 Panel-level cleanup findings

- Residual outlines after video are panel ghosting rather than framebuffer
  content; cleanup behavior, GC16 `update_mode=1` results and the rejected
  active-video full-panel cleanup are documented in
  `docs/12-browser-performance.md` sections 12.2.2 and 12.3.1.
- Waveform-specific conclusion: the on-disk `/mnt/wfm` blob was never modified,
  the original waveform is always recoverable, and scoped profile files/reload
  validation are above.

