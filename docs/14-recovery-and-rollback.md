# 14 — Files changed, backups and recovery / rollback

**In plain English:** Lists every file changed on the device, where the backups live, and the exact commands to undo each modification. Use it before editing or when recovering a change.

**Risk:** medium — rollback commands overwrite system files; verify backups and run `mntroot rw` (this unit's persistent `rw` rootfs is a debug-only convenience).

## In this document
- **14.1** How to use this doc — what lives here vs the verification checklist
- **14.2** Files changed on the device — quick inventory
- **14.3** Backups on device — where stock copies live
- **14.4** Recovery / rollback — restore procedures
- **14.5** Notes — browser/waveform pointers and general rules

## 14.1 How to use this doc

Use this document before editing the device or when undoing a change: section 14.2 lists every file changed, section 14.3 lists where stock backups live, and section 14.4 gives the exact restore commands. For read-only health checks see `docs/07-verification.md`.

## 14.2 Files changed on the device (quick list)

Rootfs (run `mntroot rw`; this unit's persistent `rw` rootfs is debug-only):

- `/etc/upstart/koreader.conf` — early hook: userstore bind + `/var/local/koreader-hot-<rev>` libs/common cache, background iptables re-check loop with 0.5/1/2/4 s backoff (TCP 22 + UDP 8134), dropbear 22, full early-stop list stopped with `--no-wait`, deferred RAM saver, preflight/watchdog and in-place stock fallback (`resume_stock_inplace` restores the full early-stop list)
- `/etc/upstart/koreader-early-stop.conf` — stops late-starting heavy lab126 children with `--no-wait` in normal KOReader mode (skips stock/fallback); keep its `JOBS` list in sync with `EARLY_STOPPED_JOBS` in `koreader.conf`
- `/etc/upstart/appmgrd.conf` — post-start skips the mesquite overlay copy only when `/var/local/mesquite` has a firmware-matching `/var/local/mesquite/.koreader-seeded` marker and key files; otherwise safely merges `/opt/var/local/mesquite` into the existing tree
- `/etc/upstart/x.conf` — `start on manual_x`; `eink_tune` preload + cleanup env; unsets `LD_PRELOAD` in stock mode
- `/etc/upstart/bootguard.conf` — last-resort stock-X fallback if `/mnt/us` hook never runs
- `/etc/upstart/system_setup_after_shpm.conf` — added `start on started system_setup`
- `/etc/upstart/userstore_common_utils` — deferred `/mnt/us` `*.tmp` cleanup off the boot path
- `/etc/upstart/zram_setup.conf` — single zram owner: creates 512 MiB swap when absent (guarded, no hook race)
- `/etc/upstart/system.conf` — **debug-only:** post-start final remount changed `ro` → `rw` so `/` stays writable; normal installs should keep stock `ro`; exact copy in `device/etc/upstart/system.conf`
- `/etc/upstart/jobman_recovery.conf` → `.disabled`
- `/etc/upstart/koreader-ssh.conf` / `koreader-sshd.conf` → `.disabled`
- `/etc/upstart/splash` — splash functions stubbed
- `/etc/profile` — TERM/TERMINFO tweak (optional)
- `/var/local/system/motd` (via `/etc/motd` symlink) — emptied
- `/usr/bin/audiomgrd` — `0x5edc` 2-channel patch
- `/usr/lib/libbluetooth.so` — `0xdbfe8` patch (`num_channel=1` → `2`; the
  optional `0xde770` SBC-mode force was reverted to keep stock negotiation)
- `/usr/bin/powerd` — `0x14888` splash/framework-ready check always returns 1
  (`mov r0,#1; bx lr`), so Exit → Sleep / auto-suspend work without the Amazon
  framework

User store (`/mnt/us`, always writable):

- `/mnt/us/koreader/koreader.sh` — skip pillow disable LIPC; drop `stored` from `TOGGLED_SERVICES` (avoids Mesquite restart reboot on early failure); `KOREADER_FASTBOOT=1` skips the 250 ms pillow-redraw sleep and the duplicate `TOGGLED_SERVICES` stop loop; adds `/mnt/us/koreader/bin` to `PATH`; `crash.log` rotates only when >500000 bytes; asynchronous `/sbin/stop --no-wait`, exit `/sbin/start`
- `/mnt/us/koreader/bin/lipc-wait-event` — PATH shim that waits for `lipc-probe com.lab126.powerd` then execs `/usr/bin/lipc-wait-event`; prevents the early-boot EPIPE fake-input busy loop; logs wait count to `/var/tmp/lipc-wait-event.log`
- `/mnt/us/koreader/hot-cache-libs.sh` — builds `/var/local/koreader-hot-<git-rev>/{libs,common}` ext3 cache for the boot hook; cache dir not in repo
- `/var/local/koreader-hot-<git-rev>/` — generated ext3 cache (20.8 MB); safe to delete/rebuild; hook falls back to `/mnt/us` when absent
- `/var/local/mesquite/.koreader-seeded` — generated firmware-keyed seed marker; delete to force the appmgrd mesquite repair/overlay copy on next boot
- `/mnt/us/koreader/plugins/kinamp.koplugin/main.lua` — lazy-loads `kinamp_player`/`kinamp_backend` on first use; Dispatcher action registration preserved
- `/mnt/us/browser112/waveform_profile.sh` — scoped waveform loader with stock fallback and `/var/local/waveform-profiles/*.wbf` raw cache; logs to `/mnt/us/koreader-boot.log`
- `/mnt/us/battery-log.sh` — battery/thermal/CPU CSV logger; `/etc/upstart/battery-log.conf` starts it at boot; output `/mnt/us/battery-log.csv`
- `/mnt/us/koreader/patches/1-kindle-frontlight-sysfs.lua` + `2-kindle-{home,quick-settings,exit-reboot,boot-ready}.lua` + `kindle-quicksettings-impl.lua` (lazy Quick settings body)
- `/mnt/us/koreader/settings.reader.lua` — includes `plugins_disabled` for 10 unused stock plugins (`calibre cloudstorage exporter hello japanese newsdownloader opds qrclipboard vocabbuilder wallabag`); `settings/gestures.lua`
- `/mnt/us/koreader/frontend/ui/elements/{filemanager,reader}_menu_order.lua`
  — `"terminal"` added (optional/legacy from kTerm experiments)
- `/mnt/us/KinAMP/KinAMP` — Bluetooth button patch
- `/mnt/us/KinAMP/bt_menu.lua`, `bt_menu.sh` — GTK picker
- `/mnt/us/documents/kinamp.sh` — KOReader-aware wrapper
- `/mnt/us/frontlight.conf` — saved `warmth brightness`
- `/mnt/us/music/testing/test_{left,right}_channel.wav` — test tones
- `/mnt/us/documents/KOReader.sh.sdr`, `kTerm.sdr` moved to backup (history
  cleanup); `history.lua` trimmed
- `/mnt/us/boot-stock` — temporary one-shot fallback flag (auto-removed)
- `/mnt/us/disable-mods` — optional persistent stock-mode flag (not present normally)
- `/mnt/us/koreader-boot.log` — boot/fallback decisions

## 14.3 Backups on device

| File | Backup |
|---|---|
| `/mnt/us/koreader/koreader.sh` | `/mnt/us/koreader/koreader.sh.bak-fastboot`; `/mnt/us/koreader/koreader.sh.bak-before-stored-fix`; `/mnt/us/backups/pre-boot-storm/koreader.sh`; `/mnt/us/backups/pre-review-fixes/koreader.sh` |
| `/mnt/us/koreader/plugins/kinamp.koplugin/main.lua` | `/mnt/us/backups/pre-review-fixes/kinamp-main.lua` |
| `/mnt/us/koreader/bin/lipc-wait-event` | New file (no stock counterpart); delete to remove the shim and revert to stock helper |
| `/mnt/us/koreader/settings.reader.lua` | `/mnt/us/backups/pre-review-fixes/settings.reader.lua`; `/var/local/koreader-ux-backup/settings.reader.lua`, `settings.reader.lua.bak` |
| `/etc/upstart/appmgrd.conf` | `/mnt/us/backups/pre-boot-storm/appmgrd.conf`; `/mnt/us/backups/pre-review-fixes/appmgrd.conf` |
| `/etc/upstart/koreader.conf` (latest) | `/mnt/us/backups/pre-boot-storm/koreader.conf`; `/mnt/us/backups/pre-review-fixes/koreader.conf`; `/mnt/us/backups/koreader.conf.pre-port22`; repo `device/` |
| `/etc/upstart/koreader-early-stop.conf` | New file (no stock counterpart); `/mnt/us/backups/pre-review-fixes/koreader-early-stop.conf`; delete to remove the early-stop job |
| `/etc/upstart/filesystems_userstore.conf` | Unmodified stock copy; temporary profiling copy backed up in `/mnt/us/backups/pre-review-fixes/filesystems_userstore.conf` (md5 `577976b5f57efe60208c624dd284917b`) |
| `/mnt/us/browser112/browser112.sh`, `/etc/upstart/koreader.conf`, `/etc/upstart/bootguard.conf` | `/mnt/us/backups/pre-waveform-lifecycle/{browser112.sh,koreader.conf,bootguard.conf}` |
| Boot-timing files: `userstore_common_utils`, `koreader.conf`, `zram_setup.conf`, `browser112.sh`, `chrome112.sh`, `waveform_profile.sh`, `koreader.sh`, old `2-kindle-frontlight-sysfs.lua` (now `1-kindle-frontlight-sysfs.lua`) | `/mnt/us/backups/pre-boot-timing/` |
| Early frontlight patch / launch cleanup / lazy Quick settings | `/mnt/us/backups/pre-early-patch/`, `/mnt/us/backups/pre-lazy-patch/` |
| `/mnt/us/koreader/patches/*` | `/var/local/koreader-ux-backup/patches/`; pre-boot-hardening copies for `exit-reboot` in `/mnt/us/backups/pre-boot-hardening/` |
| `/etc/upstart/koreader.conf`, `/etc/upstart/x.conf` | `/mnt/us/backups/pre-boot-hardening/{koreader.conf,x.conf}`; repo `device/` tree |
| `/etc/upstart/system.conf` (debug-only change) | Repo `device/etc/upstart/system.conf`; stock line is `mount -o ro,remount /` under `#Mounting root RO` (no on-device stock backup) |
| `/mnt/us/koreader/settings.reader.lua` | `/var/local/koreader-ux-backup/settings.reader.lua`, `settings.reader.lua.bak` |
| `/mnt/us/koreader/settings/gestures.lua` | `/var/local/koreader-ux-backup/settings/`, `/var/local/koreader-ux-backup/gestures/` |
| `/mnt/us/koreader/history.lua` | `/var/local/koreader-ux-backup/history.lua` |
| `/etc/upstart/x.conf` | `/etc/upstart/x.conf.bak-ondemand` |
| `/etc/upstart/system_setup_after_shpm.conf` | `/etc/upstart/system_setup_after_shpm.conf.bak-nojobman` |
| `/etc/upstart/koreader.conf` | `/etc/upstart/koreader.conf.bak-*` (several iterations), `/mnt/us/backups/koreader.conf.pre-port22` |
| `/etc/upstart/jobman_recovery.conf` | `/etc/upstart/jobman_recovery.conf.disabled` |
| `/var/local/system/motd` | `/var/local/koreader-ux-backup/motd.bak` (stock NOTICE banner) |
| `/usr/bin/audiomgrd` | `/var/local/koreader-ux-backup/audiomgrd.orig` |
| `/usr/lib/libbluetooth.so` | `/var/local/koreader-ux-backup/libbluetooth.so.orig` |
| `/usr/bin/powerd` | `/mnt/us/backups/powerd.orig` |
| `/mnt/us/KinAMP/KinAMP` | `/mnt/us/KinAMP/KinAMP.bak-bt` |
| `/mnt/us/documents/kinamp.sh` | `/mnt/us/documents/kinamp.sh.bak`, `kinamp.sh.bak-ondemand` |
| `/mnt/us/documents/kTerm.sh` | `/mnt/us/documents/kTerm.sh.bak`, `kTerm.sh.bak-ondemand` |
| `/mnt/us/koreader/patches/2-kindle-exit-reboot.lua` | `.bak-before-poweroff` |

Intermediate Bluetooth backup kept: `/var/local/koreader-ux-backup/libbluetooth.so.stereo3-numch2`
(md5 `57a97331bccddd3f78bc35408207c492`; optional SBC-mode patch, superseded).
The final libbluetooth build is installed at `/usr/lib/libbluetooth.so` (md5
`54bc2242507b184920c31b714af77e74`); regenerate from stock with
`tools/patch_binaries.py` if needed.

## 14.4 Recovery / rollback

Run `mntroot rw` before restoring rootfs files (no-op on this unit because of the debug-only persistent `rw` rootfs); `sync` afterwards.

### 14.4.1 Restore stock binaries (Bluetooth audio)

```sh
mntroot rw
cp /var/local/koreader-ux-backup/audiomgrd.orig /usr/bin/audiomgrd
cp /var/local/koreader-ux-backup/libbluetooth.so.orig /usr/lib/libbluetooth.so
sync
/sbin/stop acsbtfd; /sbin/stop btmanagerd; /sbin/stop audiomgrd
sleep 2
/sbin/start btmanagerd; /sbin/start acsbtfd; /sbin/start audiomgrd
```

(Save copies of the current patched builds before restoring stock if you want
to re-apply them later, or regenerate them from stock dumps with
`tools/patch_binaries.py`.)

### 14.4.2 Restore stock `powerd` (sleep / power button)

```sh
mntroot rw
cp /mnt/us/backups/powerd.orig /usr/bin/powerd
sync
reboot
```

(Stock `powerd` ignores the power button while the Amazon framework is stopped;
only restore this if you want to undo the sleep fix — see
`docs/10-sleep-and-powerd.md`.)

### 14.4.3 Restore KinAMP

```sh
cp /mnt/us/KinAMP/KinAMP.bak-bt /mnt/us/KinAMP/KinAMP
```

(Then the Bluetooth button will call pillow again and can hang when pillow is
stopped; remove or keep `bt_menu.*` as desired.)

### 14.4.4 Restore KOReader patches/settings

```sh
cp -a /var/local/koreader-ux-backup/patches/. /mnt/us/koreader/patches/   # or remove 1-kindle-*/2-kindle-*.lua/kindle-quicksettings-impl.lua
cp /mnt/us/koreader/koreader.sh.bak-fastboot /mnt/us/koreader/koreader.sh
cp /var/local/koreader-ux-backup/settings.reader.lua /mnt/us/koreader/settings.reader.lua
cp /var/local/koreader-ux-backup/gestures.lua /mnt/us/koreader/settings/gestures.lua
# Or use the pre-review-fixes copies (device-specific settings):
# cp /mnt/us/backups/pre-review-fixes/settings.reader.lua /mnt/us/koreader/settings.reader.lua
# cp /mnt/us/backups/pre-review-fixes/koreader.sh /mnt/us/koreader/koreader.sh
# cp /mnt/us/backups/pre-review-fixes/koreader.conf /etc/upstart/koreader.conf
# cp /mnt/us/backups/pre-review-fixes/koreader-early-stop.conf /etc/upstart/koreader-early-stop.conf
# cp /mnt/us/backups/pre-review-fixes/appmgrd.conf /etc/upstart/appmgrd.conf
# cp /mnt/us/backups/pre-review-fixes/kinamp-main.lua /mnt/us/koreader/plugins/kinamp.koplugin/main.lua
```

To re-enable only the trimmed stock plugins, edit `plugins_disabled` in
`/mnt/us/koreader/settings.reader.lua` (remove the entry or set it false) and
restart KOReader. To force appmgrd to re-seed mesquite, delete
`/var/local/mesquite/.koreader-seeded` and reboot.

**KOReader updates with bind mounts:** do not rely on an in-app OTA update to
replace bind-mounted directories while KOReader is running. Update between
boots/off-device and reboot; the new git-rev selects/builds a fresh
`/var/local/koreader-hot-<rev>` cache. Old `koreader-hot-*` dirs can be
removed. If you edit `libs/` or `common/` without changing git-rev, delete the
matching cache dir or rebuild with `sh /mnt/us/koreader/hot-cache-libs.sh`.

(Check backup directory contents first; some backups may be pre-edit vs
post-edit iterations.)

### 14.4.5 Restore boot hook / X behavior / motd / jobman

```sh
mntroot rw

# X auto-start as stock
cp /etc/upstart/x.conf.bak-ondemand /etc/upstart/x.conf

# Disable KOReader boot hook
mv /etc/upstart/koreader.conf /etc/upstart/koreader.conf.disabled

# Restore stock motd banner
cp /var/local/koreader-ux-backup/motd.bak /var/local/system/motd

# Optionally re-enable jobman: rename back and remove the start line
mv /etc/upstart/jobman_recovery.conf.disabled /etc/upstart/jobman_recovery.conf
cp /etc/upstart/system_setup_after_shpm.conf.bak-nojobman /etc/upstart/system_setup_after_shpm.conf

sync
```

### 14.4.6 Restore `kinamp.sh`

```sh
cp /mnt/us/documents/kinamp.sh.bak /mnt/us/documents/kinamp.sh
```

### 14.4.7 If Wi-Fi/SSH is flaky

Around X/KinAMP sessions Wi-Fi can drop for 20–60 s. Retry port 22 with
`nc -w1 -G1 <kindle-ip> 22`; `ping` often loses packets even when SSH works.

If SSH is unreachable while the device is awake, check that the Kindle is not
paused/blocked in the router's app (e.g. eero device pause: `wlan0` can have a
valid DHCP IP, `wpa_state=COMPLETED`, and DNS via the router working while TCP
to local peers/internet is silently dropped). A USB data cable to a Mac also
creates a Kindle `usb0` network: the Mac gets `192.168.15.201/24` and the Kindle
is at `192.168.15.244` (SSH port 22 is open via the stock `usb0` iptables
rule), so `ssh -p 22 root@192.168.15.244` works even when Wi-Fi/SSH is down.

### 14.4.8 Force stock UI / disable mods (USB recovery)

From a computer with no SSH, mount the Kindle drive and create an empty file at
the root of the user store (`/mnt/us`):

- `boot-stock` — next boot boots the stock Amazon UI once, removes the flag,
  and a normal reboot returns to KOReader. SSH remains available on the stock
  boot too.
- `disable-mods` — stays in stock UI mode every boot until the file is removed.

Logs: boot decisions and fallback reasons are in `/mnt/us/koreader-boot.log`.
Missing/failed KOReader startup before the ready marker already resumes stock X
in the same boot via `resume_stock_inplace` (no reboot); `boot-stock` is still
used for post-ready exit/crash and for manual recovery. The stock UI shows a
blank/white screen for roughly 1–2 minutes after boot before `KPPMainApp` maps.
If Jobman is installed/enabled, the hook defers to it or hands off
`/mnt/us/JOBMAN_RECOVERY` to Jobman's recovery menu.

### 14.4.9 Debug option: restore stock read-only rootfs boot behavior

This unit uses a **debug-only** persistent-rw rootfs change: `/etc/upstart/system.conf`
has the final root remount changed from `ro` to `rw` so `/` stays writable
(`docs/01-fast-boot-and-ssh.md` section 1.2.4). Normal installs should not apply
this change. To restore stock read-only behavior on this unit:

1. Edit `/etc/upstart/system.conf`.
2. In the `system` job's `post-start` block, under `#Mounting root RO`, change
   the final line from `mount -o rw,remount /` to `mount -o ro,remount /`. Leave
   the earlier `mount -o rw,remount /` lines (pre-start setup and OTATimeStamp
   stamping) unchanged.
3. `sync`, reboot, and verify `grep ' / ' /proc/mounts` shows `/dev/root`
   mounted `ro`. Future rootfs edits then need `mntroot rw` again.

## 14.5 Notes

- Browser config files are in the repo under `device/etc/upstart/x.conf` and
  `browser112/`; production x.conf/eink_tune.so/chrome112.sh can be restored from
  there. Waveform profiles on `/mnt/us/browser112/400_B158_*.bin.gz` include a
  stock copy; `/mnt/wfm` remains untouched. To force the stock waveform at any
  time without rebooting, run
  `sh /mnt/us/browser112/waveform_profile.sh stock`. The optional fast raw
  cache lives in `/var/local/waveform-profiles/` and is derived with
  `gzip -dc /mnt/us/browser112/400_B158_<profile>.bin.gz > /var/local/waveform-profiles/400_B158_<profile>.wbf`.
- Tooling: `tools/verify-device.sh` is a read-only stack check;
  `tools/apply-device.sh` applies `device/` files and binary patches over SSH,
  backs up overwritten files to `/mnt/us/backups/apply-<timestamp>/`, and
  MD5-checks before/after upload (use `--dry-run` first).
