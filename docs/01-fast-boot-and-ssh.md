# 01 — Fast boot, upstart chain and early SSH

**In plain English:** The Kindle boots directly into KOReader without starting X or the Amazon home (optimized 2026-12-27/28: KOReader Lua init starts around 11 s after power-on, plugins finish around 18.5–19.5 s, and the actual UI-ready marker writes around 20–21 s), while early SSH, compressed RAM swap and the Bluetooth daemons remain available. Most changes are small upstart, caching and stubbing edits.

**Risk:** medium — edits rootfs boot/upstart files; back them up and keep SSH recovery access.

## In this document
- **1.1** Goal and what changes — read this first
- **1.2** Boot chain changes — splash, X trigger, jobman/setup chain, debug-only persistent rw rootfs
- **1.3** Early KOReader hook, RAM saver and SSH — boot hook, watchdog/stock fallback, fastboot patch, SSH cleanup, motd
- **1.4** Reference — verified results and gotchas
- **1.5** Boot timing deep dive — measured phases, optimizations, remaining candidates

## 1.1 Goal and what changes

Goal: boot from power-on straight into KOReader as quickly as possible, without
starting X or the Amazon Java home, while keeping Bluetooth daemons alive and
bringing up root SSH on port 22 early. See section 1.5 for the measured boot
timeline and the 2026-12-27 time-saving changes.

All edits below are on the rootfs (`/etc`, `/usr`). Run `mntroot rw` first and
keep backups. **Debug-only exception on this unit:** `/etc/upstart/system.conf`
keeps `/dev/root` mounted `rw` (section 1.2.4), so `mntroot rw` is a no-op here;
normal installs should keep the stock read-only rootfs.

## 1.2 Boot chain changes

### 1.2.1 Suppress the boot splash bar

The splash helper functions are stubbed at the end of `/etc/upstart/splash`
(see `device/etc/upstart/splash`):

```sh
# --- KOReader boot tweak: suppress boot splash bar ---
splash_init() { return 0; }
splash_progress() { return 0; }
splash_cleanup() { return 0; }
```

This makes `splash_init`/`splash_progress`/`splash_cleanup` no-ops so the
Kindle doesn't spend boot time driving the splash progress bar. `/etc/upstart/splash.conf`
itself keeps the stock content (the loop is harmless because the helpers do
nothing).

### 1.2.2 Do not start X at boot

`/etc/upstart/x.conf` normally starts on `x_should_start` (driven by the Amazon
home). Change the trigger so X only runs when explicitly requested:

```diff
-start on x_should_start
+start on manual_x
```

Backup: `/etc/upstart/x.conf.bak-ondemand`. Start X on demand with
`/sbin/start x`; stop it with `/sbin/stop x`. See `docs/04-on-demand-x-and-kinamp.md`
section 4.2.

### 1.2.3 Disable jobman recovery and restore the setup chain

`jobman` was a third-party jailbreak helper that sat in the boot path, monitored
input for ~10 s looking for recovery and printed `[Jobman] Recovery job running...`
/ `Monitoring all input events for 10 seconds` at boot. It was disabled by
renaming:

```sh
mv /etc/upstart/jobman_recovery.conf /etc/upstart/jobman_recovery.conf.disabled
```

Because jobman used to start `system_setup_after_shpm` (and `lab126`) manually,
add the normal upstart dependency back to
`/etc/upstart/system_setup_after_shpm.conf`:

```diff
 #This upstart node handles configuring of system after coming out of shipment mode
+start on started system_setup
 stop on stopping filesystems
```

Backup: `/etc/upstart/system_setup_after_shpm.conf.bak-nojobman`.

With that, the boot chain is `system_setup` → `system_setup_after_shpm` → `lab126`
and jobman is out of the path. If you ever need jobman back, rename the file
back and drop the `start on` line.

### 1.2.4 Debug option: keep the rootfs writable at boot

**Debug/development only — not recommended for normal installs or forks.**
Keeping `/` writable removes the stock rootfs write protection (a bad script or
power loss can damage `/etc`/`/usr` without an explicit `mntroot rw`). Leave the
stock read-only behavior on normal units and run `mntroot rw` when editing.

Stock boot mounts `/` writable during early setup and then remounts it
read-only from the `system` upstart job's `post-start` block. This unit had that
final remount changed to `rw` as a debugging convenience, so `/dev/root` stays
writable for the whole uptime and `mntroot rw` is a no-op.

File: `/etc/upstart/system.conf` (exact copy in
`device/etc/upstart/system.conf`), `post-start` block around line 216:

```diff
   #Mounting root RO
-  mount -o ro,remount /
+  mount -o rw,remount /
```

The earlier `mount -o rw,remount /` lines in the same file (the pre-start setup
and the `OTATimeStamp` stamping block) are stock. The edit is only the final
remount under `#Mounting root RO`. Shutdown still runs `mntroot ro` as stock;
on the next boot `system.conf` leaves `/` mounted `rw` again.

Verify with `grep ' / ' /proc/mounts` — it should show `/dev/root` mounted `rw`.
To restore stock read-only behavior see `docs/14-recovery-and-rollback.md`
section 14.4.9.

This is **not** done by `/etc/upstart/init.sh`: that file still has its stock
2024-11-28 timestamp, and its `do_upstart`/`do_sysv` helpers only remount when
`/proc/cmdline` contains an `upstart` or `sysv` boot token. This device's
cmdline has neither, so `init.sh` just execs `/sbin/init.exe` and leaves the
mount state alone.

## 1.3 Early KOReader hook, RAM saver and SSH

### 1.3.1 Boot hook: early KOReader hook + RAM saver + SSH

`/etc/upstart/koreader.conf` (full file in `device/etc/upstart/koreader.conf`).
Its structure is:

```sh
start on mounted_userstore and loaded_touch and display_ready
task
script
    set +e
    ...  # bind base-us Lua dirs + /var/local git-rev libs/common cache
    ...  # background iptables re-check loop (TCP 22 + Calibre UDP 8134); dropbear keep-alive
    ...  # stock_mode / Jobman / preflight checks; stop non-UI telemetry/bloat subset
    ...  # load waveform profile; launch koreader.sh (KOREADER_FASTBOOT=1, nice -20 + ionice)
    ...  # wait for /var/tmp/koreader_ready (actual UI shown + 1 s), then start RAM saver
end script
```

Key points:

- Starts as soon as `mounted_userstore`, `loaded_touch` and `display_ready` are
  ready — before the Amazon home/X. No powerd wait is needed: the frontlight
  patch is now an **early priority patch** (`1-kindle-frontlight-sysfs.lua`)
  loaded before `require("device")`, so `BasePowerD:new()` gets sysfs values
  instead of calling powerd's `flIntensity` LIPC property during initial
  KindlePowerD setup.
- **512 MiB compressed RAM swap** (`disksize=536870912`) is now owned solely by
  `/etc/upstart/zram_setup.conf` (single owner; koreader.conf no longer touches
  zram, avoiding the overlapping 128/512 MiB setup race). No disk swap is
  enabled by default; see `docs/11-memory-and-swap.md` sections 11.2–11.3.
- The browser chroot image `/mnt/us/browser112.img` (1 GiB ext4 loop image) is
  **not mounted at boot**: `browser112.sh`/`chrome112.sh` mount it lazily at
  `/var/local/browser112` when the browser opens, keeping the ~0.9 s
  loop/ext4 recovery off the boot path. The image is created with
  `dd`+`mkfs.ext4` and populated from the Ubuntu 18.04 armhf chroot; current
  mount layout and measured usage are in `docs/00-ai-handoff.md`.
- One background block owns both boot-time `iptables` rules: TCP 22 (the default
  SSH port; stock firewall policy is DROP) and Calibre companion UDP 8134.
  It re-checks/inserts them every 0.5 s until `/var/tmp/koreader_ready` appears
  (up to 60 s), so an early xtables-lock race or a stock firewall refresh can
  no longer leave SSH closed. `koreader.sh` no longer adds/removes the duplicate
  8134 rule, so there is no xtables-lock contention during startup. As a result
  the UDP 8134 rule now stays in place for the whole boot session (it is no
  longer removed when KOReader exits to stock). Keep the SSH port identical to
  the `dropbear -p` flag below; older revisions used 3344.
- **Userstore fast path:** `/mnt/us` is FUSE over vfat `/mnt/base-us`.
  `koreader.conf` remounts `/mnt/base-us` `exec` and bind-mounts the pure-Lua /
  data dirs (`frontend ffi plugins resources fonts l10n`) directly from
  `/mnt/base-us/koreader` — same underlying files, no copy and no staleness.
  `libs` and `common` are bound from an ext3 cache at
  `/var/local/koreader-hot-<git-rev>/` (built by
  `/mnt/us/koreader/hot-cache-libs.sh`; if missing, that boot uses `/mnt/us`
  and the hook builds the cache in the background after 25 s). This removes
  most FUSE/fsp file reads from KOReader startup while staying OTA-safe via the
  git-rev directory name; `settings.reader.lua`, `cache`, `patches` and logs
  remain on `/mnt/us`.
- Dropbear: KOReader's bundled `/mnt/us/koreader/dropbear` run from its
  directory with `-E -R -p 22 -n`; `-R` generates host keys as needed.
  These are the flags carried over from the working setup — keep them exactly
  (root login uses the root password set on the device).
  A keep-alive loop restarts it every 5 s if it dies.
- Before Lua/plugin init the hook stops a non-UI telemetry/bloat subset with
  `--no-wait` (`battstressd logmgr perfd stackdumpd minerva_service minervad
  minervaproxy ace_messaging_service webreader playermgr playermgr_limit`).
  In addition, `/etc/upstart/koreader-early-stop.conf` runs on
  `started lab126` and stops late-starting heavy non-UI jobs with `--no-wait`
  in three quick passes (`rcm todo archive tmd minerva_service minervad
  minervaproxy ace_messaging_service battstressd logmgr perfd stackdumpd
  playermgr playermgr_limit scanner otav3 otaupd webreader kfxreader kfxview`).
  It skips stock/fallback modes (`koreader_stock_mode`), and never touches
  wifid/wpa/WMT/Bluetooth/powerd/dbus/dynconfig/framework/lab126_gui/pillow/kb/
  stored. Using `--no-wait` matters: plain `stop` blocked for ~4.6 s on
  `minerva_service`, delaying the stops of `rcm`/`todo`/`archive`, which were
  burning 15–40% CPU during KOReader Lua init.
- `/etc/upstart/appmgrd.conf` post-start now seeds `/var/local/mesquite` from
  `/opt/var/local/mesquite` only when `/var/local/mesquite` is absent; the
  stock script otherwise copied the 6.4 MB tree over `/var/local` on every boot
  (~5 s CPU competing with KOReader startup).
- KOReader launches with `KOREADER_FASTBOOT=1` under `nice -n -20` and
  `ionice -c 1 -n 0`; the Quick settings implementation is lazy-loaded on first
  `Device.showLightDialog` call (`2-kindle-quick-settings.lua` stub with a
  `pcall(dofile, …)` InfoMessage fallback → `kindle-quicksettings-impl.lua`).
  `2-kindle-home.lua` is also lazy: it no longer requires
  `apps/reader/readerui` at boot and wraps `FileManager:showFiles()` so
  closing a book still returns to Home.
- Background RAM saver starts only after the UI-ready marker, then runs every
  10 s while `reader.lua` exists (and one more time after it exits), stopping
  the Java home (`framework`/`cvm`), chrome (`webreader`), `pillow`, `kb`,
  `lab126_gui`, and Amazon bloat jobs. **Bluetooth daemons are intentionally
  NOT in the stop lists**: `btmanagerd`, `acsbtfd`, `wmt_service`,
  `audiomgrd` stay alive.
- `koreader.sh` is launched in the background by the hook; the hook remains
  alive as the ready watchdog and exit handler. `koreader.sh` leaves `stored`
  (Mesquite) out of its `TOGGLED_SERVICES` list so an early failed start cannot
  make Mesquite crash-loop into a reboot, stops the remaining
  `TOGGLED_SERVICES` asynchronously with `/sbin/stop --no-wait` (explicit path;
  exit restart uses `/sbin/start`), and no longer runs duplicate iptables
  commands. With `KOREADER_FASTBOOT=1` it skips the 250 ms pillow-redraw
  `usleep`; it rotates `crash.log` only when it exceeds 500000 bytes instead of
  copying it every boot.
- Boot waveform loading uses the raw `.wbf` cache in
  `/var/local/waveform-profiles/` when present (fast ext3 reload), falling back
  to `/mnt/us/browser112/*.wbf` then `*.bin.gz`; see section 1.5 and
  `docs/13-eink-panel-and-waveform.md` section 13.3.1.
#### 1.3.1.1 Boot coordinator, watchdog and stock fallback

The hook keeps the Amazon boot chain running until KOReader proves it is ready,
so an early failure returns to the normal stock UI in the same boot:

- Normal boot clears stale markers and logs to `/mnt/us/koreader-boot.log`.
  It leaves framework/lab126_gui/pillow/kb/stored and the rest of the stock
  chain untouched.
- Preflight: if `/mnt/us/koreader/reader.lua` is missing or
  `/mnt/us/koreader/koreader.sh` is not executable, the hook calls
  `resume_stock_inplace` immediately instead of launching KOReader.
- Otherwise it launches KOReader in the background under a ready watchdog
  (60 s timeout). `patches/2-kindle-boot-ready.lua` now writes
  `/var/tmp/koreader_ready` only after a full-screen FileManager/Reader widget
  is shown, plus a 1 s settle delay (actual UI-ready marker, not a fixed timer).
- If the launcher dies or the ready marker never appears before timeout, the
  hook kills leftover KOReader processes and calls `resume_stock_inplace` in the
  same boot: it touches `/var/tmp/koreader_stock_mode`, restores `rcm todo
  archive tmd` if they were stopped early, waits for `dbus`/`dynconfig`, and
  starts stock X via `/sbin/start x`. The stock chain was never stopped, so the
  normal Amazon UI comes up without a reboot.
- Once the UI-ready marker appears, the hook logs `KOReader ready` and starts
  the background RAM saver; that is the only point where the Amazon UI services
  are stopped.
- Boot bloat subset (`battstressd`, telemetry, etc.) is stopped before launch
  and late starters are caught by `koreader-early-stop.conf`; core stock-UI
  services stay running for in-place fallback (the early-stop job skips stock
  mode).
- Post-ready exit/crash: if `/var/tmp/koreader_shutdown` (touched by
  `2-kindle-exit-reboot.lua` for intentional Reboot/Power off) is absent, the
  hook touches `/mnt/us/boot-stock`, syncs and reboots. On the next boot
  `stock_mode()` consumes `/mnt/us/boot-stock` (one-shot), touches
  `/var/tmp/koreader_stock_mode`, skips stopping framework services and
  KOReader, and starts X via `/sbin/start x` for the normal Amazon UI. A normal
  reboot returns to KOReader.
- `/mnt/us/disable-mods` is a persistent equivalent (stays in stock mode until
  removed via USB/SSH). Both flags live at the root of the USB-visible user
  drive; stock mode keeps SSH on port 22.
- `x.conf` unsets `LD_PRELOAD` (no `eink_tune`) whenever
  `/var/tmp/koreader_stock_mode` exists, so stock modes get stock refresh.
- Stock UI displays a blank/white screen for roughly 1–2 minutes after boot
  (about 70–80 s after stock X starts) before `KPPMainApp` maps its window;
  verify the actual `KPPMainApp` X window, not just running processes.
- Optional Jobman: if `/mnt/us/JOBMAN_RECOVERY` + `/mnt/us/jobman/jobman` exist,
  the hook runs Jobman's recovery menu (honoring
  `/var/tmp/JOBMAN_START_KOREADER`; otherwise resumes stock UI). If Jobman's own
  upstart job is enabled, the hook defers to it. Jobman is not bundled.
- `bootguard.conf` is a last-resort 30 s job: if the main hook never ran (e.g.
  `/mnt/us` failed to mount), it starts stock X directly.
- `koreader.sh` omits `stored` from `TOGGLED_SERVICES`: Mesquite `stored` has a
  5-restart reboot guard and can crash-loop if started by `koreader.sh` cleanup
  before X/framework are ready.
- Boot reliability depends on `1-kindle-frontlight-sysfs.lua` loading early
  (priority `1-` before `require("device")`) and not requiring `device` itself;
  it overrides `KindlePowerD` methods before `BasePowerD:new()` reads
  `frontlightIntensityHW()`, so initial PowerD init uses sysfs and no longer
  races powerd LIPC. Its `is_our_device()` check uses
  `self.fl_intensity_files[1] == FL_FILE` (previously the nonexistent singular
  `fl_intensity_file`).

Verified on device: normal boot; missing `reader.lua` -> stock UI in the same
boot via preflight (no reboot); failing `reader.lua` -> watchdog + stock UI in
the same boot (no reboot); one-shot boot-stock -> stock UI -> reboot back to
KOReader; `disable-mods` persistent stock and removal back to normal boot;
post-ready `reader.lua` kill -> automatic one-shot stock fallback. Interactive
Reboot/Power off menu marker path was not exercised over SSH.

### 1.3.2 KOReader fastboot patch

In `/mnt/us/koreader/koreader.sh` the `disableEnablePillow` LIPC call is skipped
because pillow is already stopped by the hook and the LIPC call could block for
~10 s waiting on it:

```diff
-            lipc-set-prop com.lab126.pillow disableEnablePillow disable
+            # [fastboot patch] pillow is stopped by koreader boot hook; skip 10s lipc timeout
```

`TOGGLED_SERVICES` drops `stored` so a failed early start cannot trigger
Mesquite's restart-reboot guard, stops the remaining services asynchronously,
and no longer runs synchronous iptables commands (the hook owns all boot-time
rules). Backups: `/mnt/us/koreader/koreader.sh.bak-fastboot`,
`/mnt/us/koreader/koreader.sh.bak-before-stored-fix`, and
`/mnt/us/backups/pre-early-patch/koreader.sh` /
`/mnt/us/backups/pre-lazy-patch/koreader.sh`.

### 1.3.3 SSH cleanup + motd

- The old SSH upstart jobs are left disabled to avoid fights over ports:
  `/etc/upstart/koreader-ssh.conf.disabled` and
  `/etc/upstart/koreader-sshd.conf.disabled`.
- KOReader's own SSH plugin settings are off: `SSH_autostart = false`,
  `SSH_port = 3333` in `settings.reader.lua`.
- `/etc/motd` is a symlink to `/var/local/system/motd`. That file contained the
  big `NOTICE / ERROR` rootfs banner that showed as a popup/extra output on
  login. It was emptied (0 bytes). Original saved at
  `/var/local/koreader-ux-backup/motd.bak` (also in this repo as
  `device/var/local/koreader-ux-backup/motd.bak`).

```sh
mntroot rw
cp /var/local/system/motd /var/local/koreader-ux-backup/motd.bak
: > /var/local/system/motd
```

(`/etc/motd` stays a symlink; don't replace it.)

### 1.3.4 Optional `/etc/profile` terminal tweak

`/etc/profile` has a terminal default appended (useful if kTerm/serial shell is
ever used):

```sh
export TERM=linux
export TERMINFO=/var/local/alpine/usr/share/terminfo:/usr/share/terminfo:/lib/terminfo:/etc/terminfo
```

(PATH also has repeated `/mnt/us/kpm/packages/bin` entries from prior setup;
harmless. See `device/etc/profile`.)

## 1.4 Reference: verification results and gotchas

Measured on this unit after reboot:

- Optimized 2026-12-28: KOReader Lua init (`Current time`) starts around
  **11 s** after power-on; the early frontlight patch applies around
  **11.5–12 s**, the boot-ready/late patches around **15–16 s**, plugins finish
  around **18.5–19.5 s**, and `/var/tmp/koreader_ready` (actual full-screen UI
  shown + 1 s settle) is written around **20–21 s** (see section 1.5; varies
  ~±1–2 s by boot because of stock boot-storm contention). The usable-UI gain
  from the previous safe boot is roughly **1.5–2 s**; sub-18 s was not reached.
- `Xorg`/`awesome`/`blanket` are **not** running, and `powerd` is running by the
  time the KOReader UI is usable.
- `MemAvailable` ≈ **223 MB** in the original idle snapshot (later measurements
  with KOReader idle show ~350–370 MB; depends on caches/apps).
- Swap: `/dev/zram0` active, 512 MiB (`/proc/swaps` shows `524284` kB), `lzo`,
  `vm.swappiness=60`, 0 kB used at idle; see `docs/11-memory-and-swap.md`
  section 11.1.
- `ssh -p 22 root@<ip>` works early; output is clean (no motd banner).

### 1.4.1 Gotchas

- Avoid `ps -o` (BusyBox ps doesn't support it); inspect `/proc/*/comm` or
  `/proc/*/stat` and `initctl list`.
- `mntroot rw` persists until reboot (or `mntroot ro`), but `/mnt/us` is always
  writable (FAT).
- Don't run `eips --help` on this device; it can hang.
- After editing rootfs files, sync before reboot.

## 1.5 Boot timing deep dive (2026-12-27/28)

Measured using `dmesg` timestamps, upstart `f_milestone` syslog lines,
`/mnt/us/koreader-boot.log`, `/mnt/us/koreader/crash.log` timestamps and
`/proc/uptime` phase logs. Wall times are normalized to kernel start (uptime 0)
and rounded to ~0.5 s; recent boots vary by ~±1–2 s because stock boot work
still contends with KOReader's Lua/plugin phase (individual module loads can
stretch from 0.1 s to 1–2 s depending on what stock service/IO is active).

| Milestone | Earlier safe boot (commit 53d3ea4) | Final (2026-12-28 00:04–00:08 boots) | Change |
|---|---:|---:|---:|
| `mounted_userstore` event (`fs50`) | ~10.2–10.4 s | ~10.2–10.4 s | unchanged |
| waveform reload done | ~10.5 s | ~10.5 s | unchanged |
| `koreader.conf` records wrapper PID | ~10.0–10.6 s | ~10.0–10.6 s | unchanged |
| `reader.lua` Lua init starts (`Current time` log) | ~10.5–11.0 s | ~11.0–11.5 s | ~+0.3 s |
| early frontlight patch applied (`1-kindle-*`) | ~10.5–11.0 s (prev. patch order) | ~11.5–12.0 s | — |
| Quick settings patch / plugins loaded | ~19 / ~20–21 s | ~18–19 / ~18.5–19.5 s | ~−1 to −1.5 s |
| `/var/tmp/koreader_ready` marker | ~22–23 s (UI shown + 1 s) | ~20–21 s (UI shown + 1 s) | ~−1.5 to −2 s |

The old marker before commit `53d3ea4` was a fixed 5 s schedule after the
boot-ready patch; it now fires after a full-screen FileManager/Reader widget
(`covers_fullscreen`) is shown plus a 1 s settle delay, so `KOReader ready` in
the boot log is an actual UI-ready timestamp. The current result is ~20–21 s
UI-ready, not yet the sub-18 s target: remaining time is ~10 s pre-hook boot
and ~8–9.5 s from Lua init to UI-ready.

Implemented time-saving and hardening changes:

1. **Deferred `/mnt/us` `*.tmp` cleanup** (`/etc/upstart/userstore_common_utils`):
   the cold `find /mnt/us/. -type f -name '*.tmp' -exec rm -f {} \;` took ~2 s
   and blocked `mounted_userstore`. It now runs detached via `nohup setsid`
   after a 15 s delay (verified it still removes a test `.tmp` file).
2. **Lazy browser112.img mount** (`browser112.sh` / `chrome112.sh`): removed the
   ~0.9 s ext4 loop recovery from the boot hook; the image mounts only when the
   browser opens.
3. **Raw waveform cache on `/var/local/waveform-profiles/*.wbf`**:
   `waveform_profile.sh` prefers raw `.wbf` on local ext3 (~0.1–0.4 s cold reload
   at boot) over gzip on FUSE (~1.6 s) and raw on FUSE (~2.5 s), with `/mnt/us`
   raw/gzip fallbacks. Raw files are derived from the canonical
   `/mnt/us/browser112/400_B158_*.bin.gz` profiles and are not in the repo.
4. **Early-priority frontlight patch** (`patches/1-kindle-frontlight-sysfs.lua`):
   renamed from `2-` and no longer requires `device`; it loads before
   `require("device")` and overrides `KindlePowerD` methods so initial
   `BasePowerD:new()` reads sysfs instead of powerd `flIntensity`. Removed the
   ~2–3 s explicit powerd LIPC wait from `koreader.conf`.
5. **One background iptables block** in `koreader.conf` owns both TCP 22 and
   Calibre UDP 8134; it now re-checks/inserts them every 0.5 s until the
   UI-ready marker (up to 60 s) so xtables-lock races or stock firewall
   refreshes cannot leave SSH closed. `koreader.sh` no longer adds/removes the
   duplicate 8134 rule; the UDP rule remains for the whole boot session.
6. **Single zram owner** (`/etc/upstart/zram_setup.conf`): creates the 512 MiB
   zram swap once when `/dev/zram0` is absent (with `set +e` so optional
   `swapoff` cannot abort the job); `koreader.conf` no longer races it.
7. **Early non-UI bloat stop + late-starter stopper**: the hook stops telemetry/
   logging/bloat with `--no-wait`; `koreader-early-stop.conf` runs on
   `started lab126` and stops `rcm todo archive tmd minerva* playermgr*
   battstressd logmgr perfd stackdumpd webreader scanner otav3 otaupd
   kfxreader/kfxview` etc. in three `--no-wait` passes. It skips stock/fallback
   mode and never touches Wi-Fi/Bluetooth/powerd/framework/stock-UI services.
   Plain `stop` was measured blocking ~4.6 s on `minerva_service`; `--no-wait`
   removes that delay. `resume_stock_inplace` restores `rcm todo archive tmd`.
8. **Skip `appmgrd` mesquite reseed**: `/etc/upstart/appmgrd.conf` post-start
   now copies `/opt/var/local/mesquite` only when `/var/local/mesquite` is
   missing, removing a ~5 s CPU copy on every boot.
9. **Lazy Quick settings + Home**: `2-kindle-quick-settings.lua` loads
   `kindle-quicksettings-impl.lua` only on first use with `pcall`/InfoMessage
   fallback; `2-kindle-home.lua` no longer requires `apps/reader/readerui` at
   boot and wraps `FileManager:showFiles()` to return to Home after closing a
   book.
10. **UI-ready marker**: `2-kindle-boot-ready.lua` hooks `UIManager.show` and
    writes `/var/tmp/koreader_ready` 1 s after the first full-screen widget is
    shown.
11. **Userstore filesystem fast path**: bind pure-Lua/data dirs from
    `/mnt/base-us/koreader` (bypassing FUSE/fsp without copying) and bind
    `libs`/`common` from a git-rev–keyed `/var/local/koreader-hot-<rev>` ext3
    cache built by `hot-cache-libs.sh` (background-built if missing;
    `--no-wait`/hot-cache behavior falls back to `/mnt/us` silently).
12. **`koreader.sh` trims**: `KOREADER_FASTBOOT=1` skips the 250 ms
    pillow-redraw `usleep`; `crash.log` rotates only when >500000 bytes;
    `TOGGLED_SERVICES` stops use explicit `/sbin/stop --no-wait`; exit restarts
    use `/sbin/start`.
13. **Scheduler priority**: KOReader launches under `nice -n -20` and
    `ionice -c 1 -n 0` (tested along with the other changes; effect is small
    compared with eliminating contention, but boot stayed stable).

Remaining candidates (not changed):

- `modprobe g_mass_storage` in `filesystems_userstore` pre-start (~0.8 s and
  still on the critical path); deferring it may affect USB mass-storage export,
  so this was left untouched.
- Rootfs ext3 journal recovery / `e2fsck` warning in early boot (~0.75 s);
  needs an offline filesystem check, not a live edit.
- KOReader Lua/plugin phase still takes ~8–9.5 s while overlapping the stock
  boot storm; most remaining contention is stock services (`btmanagerd`, `fsp`,
  `loop0`, `syslog-ng`, framework startup) and single-threaded Lua compile
  phases. Next: lazy-load KinAMP `Dispatcher`/player/backend and unused stock
  plugins, prewarm/move remaining hot files, and re-profile CPU/FUSE during
  10–22 s.
- `zram_setup` still sleeps forever after its guard; harmless but could be
  disabled if the hook is guaranteed to run.
