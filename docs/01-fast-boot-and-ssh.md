# 01 — Fast boot, upstart chain and early SSH

**In plain English:** The Kindle boots directly into KOReader in about 20 seconds without starting X or the Amazon home, while early SSH, compressed RAM swap and the Bluetooth daemons remain available. Most changes are small upstart and stubbing edits.

**Risk:** medium — edits rootfs boot/upstart files; back them up and keep SSH recovery access.

## In this document
- **1.1** Goal and what changes — read this first
- **1.2** Boot chain changes — splash, X trigger, jobman/setup chain
- **1.3** Early KOReader hook, RAM saver and SSH — boot hook, watchdog/stock fallback, fastboot patch, SSH cleanup, motd
- **1.4** Reference — verified results and gotchas

## 1.1 Goal and what changes

Goal: boot from power-on straight into KOReader in ~20–21 s, without starting X
or the Amazon Java home, while keeping Bluetooth daemons alive and bringing up
root SSH on port 22 early.

All edits below are on the read-only rootfs (`/etc`, `/usr`): run `mntroot rw`
first and keep backups.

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

## 1.3 Early KOReader hook, RAM saver and SSH

### 1.3.1 Boot hook: early KOReader hook + RAM saver + SSH

`/etc/upstart/koreader.conf` (full file in `device/etc/upstart/koreader.conf`):

```sh
start on mounted_userstore and started powerd and loaded_touch and display_ready
task
script
    # Enlarge compressed RAM swap for Chromium 112
    swapoff /dev/zram0 2>/dev/null; echo 1 > /sys/block/zram0/reset 2>/dev/null; echo 536870912 > /sys/block/zram0/disksize 2>/dev/null; mkswap /dev/zram0 >/dev/null 2>&1; swapon /dev/zram0 2>/dev/null
    # Mount the browser112 chroot from an ext4 image on /mnt/us to keep /var/local free
    mkdir -p /var/local/browser112
    if [ -f /mnt/us/browser112.img ]; then
        mountpoint -q /var/local/browser112 || mount -t ext4 -o loop,rw,noatime /mnt/us/browser112.img /var/local/browser112 2>/dev/null
    fi
    iptables -C INPUT -p tcp --dport 22 -m conntrack --ctstate NEW,ESTABLISHED -j ACCEPT 2>/dev/null || iptables -I INPUT 1 -p tcp --dport 22 -m conntrack --ctstate NEW,ESTABLISHED -j ACCEPT 2>/dev/null
    nohup /bin/sh -c 'while true; do cd /mnt/us/koreader 2>/dev/null && ./dropbear -E -R -p 22 -n >>/tmp/sshd-koreader.err 2>&1; sleep 5; done' >/dev/null 2>&1 &
    nohup setsid /bin/sh -c '
      i=0
      while [ $i -lt 600 ]; do
        i=$((i+1))
        /sbin/stop framework 2>/dev/null; /sbin/stop framework_setup 2>/dev/null; /sbin/stop pillow 2>/dev/null; /sbin/stop kb 2>/dev/null; /sbin/stop lab126_gui 2>/dev/null
        for j in tmd contentpackd minerva_service minervad minervaproxy ace_messaging_service battstressd logmgr webreader playermgr playermgr_limit statusbar phd acedropboxd ace_eventmgr stackdumpd perfd dynconfig; do /sbin/stop "$j" 2>/dev/null; done
        killall -9 kterm JunoStatusBarDriver certmand ADM cvm 2>/dev/null
        if [ $i -gt 6 ]; then pidof reader.lua >/dev/null 2>&1 || break; fi
        sleep 10
      done
    ' >/dev/null 2>&1 &
    /mnt/us/koreader/koreader.sh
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
- Background RAM saver runs every 10 s while `reader.lua` exists (and one more
  time after it exits), stopping the Java home (`framework`/`cvm`), chrome
  (`webreader`), `pillow`, `kb`, `lab126_gui`, and Amazon bloat jobs.
  **Bluetooth daemons are intentionally NOT in the stop lists**:
  `btmanagerd`, `acsbtfd`, `wmt_service`, `audiomgrd` stay alive.
- `/mnt/us/koreader/koreader.sh` runs in the foreground (the task blocks until
  KOReader exits).

#### 1.3.1.1 Boot coordinator, watchdog and stock fallback

The hook uses a one-shot stock fallback so a failed KOReader start never leaves a
dead UI:

- Normal boot clears stale markers, starts KOReader in the background under a
  60 s ready watchdog, and logs to `/mnt/us/koreader-boot.log`.
- `patches/2-kindle-boot-ready.lua` writes `/var/tmp/koreader_ready` 5 s after
  the UI loop starts.
- If KOReader exits/crashes/startup times out without `/var/tmp/koreader_shutdown`
  (touched by `2-kindle-exit-reboot.lua` for intentional Reboot/Power off), the
  hook touches `/mnt/us/boot-stock`, syncs and reboots.
- On the next boot `stock_mode()` consumes `/mnt/us/boot-stock` (one-shot),
  touches `/var/tmp/koreader_stock_mode`, skips stopping framework services and
  KOReader, and starts X via `/sbin/start x` for the normal Amazon UI. The stock
  chain then comes up normally; normal reboot returns to KOReader.
- `/mnt/us/disable-mods` is a persistent equivalent (stays in stock mode until
  removed via USB/SSH). Both flags live at the root of the USB-visible user
  drive; stock mode keeps SSH on port 22.
- `x.conf` unsets `LD_PRELOAD` (no `eink_tune`) when
  `/var/tmp/koreader_stock_mode` exists so stock UI gets stock refresh.
- Optional Jobman: if `/mnt/us/JOBMAN_RECOVERY` + `/mnt/us/jobman/jobman` exist,
  the hook runs Jobman's recovery menu (honoring
  `/var/tmp/JOBMAN_START_KOREADER`; otherwise resumes stock UI). If Jobman's own
  upstart job is enabled, the hook defers to it. Jobman is not bundled.
- `bootguard.conf` is a last-resort 30 s job: if the main hook never ran (e.g.
  `/mnt/us` failed to mount), it starts stock X directly.

Verified on device: normal boot; one-shot boot-stock -> stock UI -> reboot back
to KOReader; killing reader.lua -> automatic stock fallback; missing
`reader.lua` -> watchdog stock fallback; `disable-mods` persistent stock and
removal back to normal boot. Interactive Reboot/Power off menu marker path was
not exercised over SSH.

### 1.3.2 KOReader fastboot patch

In `/mnt/us/koreader/koreader.sh` the `disableEnablePillow` LIPC call is skipped
because pillow is already stopped by the hook and the LIPC call could block for
~10 s waiting on it:

```diff
-            lipc-set-prop com.lab126.pillow disableEnablePillow disable
+            # [fastboot patch] pillow is stopped by koreader boot hook; skip 10s lipc timeout
```

Backup: `/mnt/us/koreader/koreader.sh.bak-fastboot`.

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
