# 01 — Fast boot, upstart chain and early SSH

**In plain English:** The Kindle boots directly into KOReader in about 20 seconds without starting X or the Amazon home, while early SSH, compressed RAM swap and the Bluetooth daemons remain available. Most changes are small upstart and stubbing edits.

**Risk:** medium — edits rootfs boot/upstart files; back them up and keep SSH recovery access.

## In this document
- **1.1** Goal and what changes — read this first
- **1.2** Boot chain changes — splash, X trigger, jobman/setup chain, debug-only persistent rw rootfs
- **1.3** Early KOReader hook, RAM saver and SSH — boot hook, watchdog/stock fallback, fastboot patch, SSH cleanup, motd
- **1.4** Reference — verified results and gotchas

## 1.1 Goal and what changes

Goal: boot from power-on straight into KOReader in ~20–21 s, without starting X
or the Amazon Java home, while keeping Bluetooth daemons alive and bringing up
root SSH on port 22 early.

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
start on mounted_userstore and started powerd and loaded_touch and display_ready
task
script
    set +e
    ...  # zram swap, browser112 image mount, iptables 22, dropbear keep-alive
    ...  # stock_mode / Jobman / preflight checks; launch koreader.sh in background
    ...  # wait for /var/tmp/koreader_ready, then start the RAM saver
end script
```

Key points:

- Starts very early (`mounted_userstore`, `powerd`, `loaded_touch`, `display_ready`)
  — before the Amazon home/X.
- First line resets `/dev/zram0` and enables **512 MiB compressed RAM swap**
  (`disksize=536870912`) before KOReader/Chromium start. No disk swap is enabled
  by default; see `docs/11-memory-and-swap.md` sections 11.2–11.3 for disk-swap
  tradeoffs and zram configuration/resizing.
- Next block mounts `/mnt/us/browser112.img` (1 GiB ext4 loop image) at
  `/var/local/browser112`, so the ~800 MB browser chroot lives on the 25 GB user
  partition and `/var/local` stays mostly free for rootfs-required files.
  The image is created with `dd`+`mkfs.ext4` and populated from the Ubuntu
  18.04 armhf chroot; current mount layout and measured usage are in
  `docs/00-ai-handoff.md`. Boot mount is verified after reboot.
- `iptables` INPUT rule opens TCP 22 (the default SSH port; needed because the
  stock firewall policy is DROP). Keep this port number identical to the
  `dropbear -p` flag below. Older revisions used 3344.
- Dropbear: KOReader's bundled `/mnt/us/koreader/dropbear` run from its
  directory with `-E -R -p 22 -n`; `-R` generates host keys as needed.
  These are the flags carried over from the working setup — keep them exactly
  (root login uses the root password set on the device).
  A keep-alive loop restarts it every 5 s if it dies.
- Background RAM saver starts only after KOReader is ready, then runs every
  10 s while `reader.lua` exists (and one more time after it exits), stopping
  the Java home (`framework`/`cvm`), chrome (`webreader`), `pillow`, `kb`,
  `lab126_gui`, and Amazon bloat jobs. **Bluetooth daemons are intentionally
  NOT in the stop lists**: `btmanagerd`, `acsbtfd`, `wmt_service`,
  `audiomgrd` stay alive.
- `koreader.sh` is launched in the background by the hook; the hook remains
  alive as the ready watchdog and exit handler. `koreader.sh` also leaves
  `stored` (Mesquite) out of its `TOGGLED_SERVICES` list so an early failed
  start cannot make Mesquite crash-loop into a reboot (see section 1.3.1.1).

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
  (60 s timeout). `patches/2-kindle-boot-ready.lua` writes
  `/var/tmp/koreader_ready` 5 s after the UI loop starts.
- If the launcher dies or the ready marker never appears before timeout, the
  hook kills leftover KOReader processes and calls `resume_stock_inplace` in the
  same boot: it touches `/var/tmp/koreader_stock_mode`, waits for
  `dbus`/`dynconfig`, and starts stock X via `/sbin/start x`. The stock chain
  was never stopped, so the normal Amazon UI comes up without a reboot.
- Once ready, the hook logs `KOReader ready` and starts the background RAM
  saver; that is the only point where the Amazon UI services are stopped.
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

`TOGGLED_SERVICES` also drops `stored` so a failed early start cannot trigger
Mesquite's restart-reboot guard. Backups:
`/mnt/us/koreader/koreader.sh.bak-fastboot` (before the stored fix) and
`/mnt/us/koreader/koreader.sh.bak-before-stored-fix` (immediately before the
stored fix).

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

- `reader.lua` is running around **20–21 s** after boot.
- `Xorg`/`awesome`/`blanket` are **not** running.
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
