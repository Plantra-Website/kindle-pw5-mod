# 07 — Verification checklist, backups and recovery

## Verification checklist

Status reflects what was tested during the original work; items marked
"verify on your unit" are implemented but worth re-checking after any change.

### SSH / boot

- [x] Root SSH on port 22 works early after boot:
  `ssh -p 22 root@<kindle-ip>` (replace with the Kindle's DHCP address).
- [x] Login output is clean (no NOTICE/ERROR banner; `wc -c /etc/motd` == 0).
- [x] After reboot: `reader.lua` running at ~20–21 s uptime, no `Xorg`/`awesome`,
      `MemAvailable` ≈ 223 MB.
- [x] `jobman` recovery prompt/log gone.
- [x] Bluetooth daemons alive after boot (`pidof btmanagerd acsbtfd audiomgrd`;
      `wmt_service` in process list).

Useful checks from SSH:

```sh
uptime
initctl list | grep -E '^(x |koreader |system_setup|jobman|lab126_gui|framework )'
pidof reader.lua Xorg KinAMP btmanagerd acsbtfd audiomgrd
grep -E 'MemFree|MemAvailable' /proc/meminfo
ls -l /etc/upstart/*.disabled
```

### KOReader UX

- [x] Home = History cover grid titled "Home / Recently read"; closing a book
      returns Home; house icon returns Home; `.sh`/non-book entries hidden.
- [x] Top-right corner tap opens Quick settings; brightness/warmth sliders,
      Wi-Fi/Night/Refresh toggles, clock/battery line shown; tap outside closes.
- [x] Frontlight moves the real LED via sysfs (`fp9966-bl1/bl0`), value saved to
      `/mnt/us/frontlight.conf`; KOReader startup does not force a value.
      (verify persistence across reboot/launch on your unit)
- [x] Exit → Power off clears the e-ink screen with FBInk before `/sbin/poweroff`
      (verify screen is blank on your unit); Exit → Reboot works.
- [x] Exit → Sleep / power button enters `Screen Saver` → `Ready to suspend` →
      kernel `mem` suspend; a short power-button press wakes to KOReader with
      frontlight, Wi-Fi and Bluetooth daemons intact (see
      `10-sleep-and-powerd.md`). Auto-suspend is enabled (`600` s) with the
      patched `powerd`; KOReader resets powerd's t1 timer every 4 min.

### KinAMP / X

- [x] Opening `kinamp.sh` from KOReader stops KOReader, starts X, launches
      KinAMP; closing KinAMP stops X and brings KOReader back.
- [x] KinAMP Bluetooth button does not freeze; opens the GTK picker
      (`xwininfo -root -tree` shows `L:D_N:dialog_ID:com.kbarni.kinamp.bt`;
      `xwd -root` screenshot showed it).
- [x] Picker Connect/Disconnect LIPC actions work (verify on your unit with
      your headset; direct `lipc-set-prop ... Connect <MAC>` verified during
      investigation).

### Bluetooth stereo

- [x] `audiomgrd` logs `OutputDataTrans:r 48000 n 2` and mixer playOut ring has
      L/R separation.
- [x] `libbluetooth` runtime shows `sampling_freq=48000 num_channel=2
      bit_per_sample=16`, SBC `channels=2 mode=2`.
- [x] Left-only 440 Hz test WAV plays only in the left ear; right-only only in
      the right ear (WH-CH720N).
- [x] `verify_bt_stereo.lua` reports `OK: stereo PCM feeding configured`.

## Files changed on the device (quick list)

Rootfs (`mntroot rw` needed):

- `/etc/upstart/koreader.conf` — early hook, dropbear 22, iptables, RAM saver
- `/etc/upstart/x.conf` — `start on manual_x`
- `/etc/upstart/system_setup_after_shpm.conf` — added `start on started system_setup`
- `/etc/upstart/jobman_recovery.conf` → `.disabled`
- `/etc/upstart/koreader-ssh.conf` / `koreader-sshd.conf` → `.disabled`
- `/etc/upstart/splash` — splashed functions stubbed
- `/etc/profile` — TERM/TERMINFO tweak (optional)
- `/var/local/system/motd` (via `/etc/motd` symlink) — emptied
- `/usr/bin/audiomgrd` — `0x5edc` 2-channel patch
- `/usr/lib/libbluetooth.so` — `0xdbfe8` patch (`num_channel=1` → `2`; the
  optional `0xde770` SBC-mode force was reverted to keep stock negotiation)
- `/usr/bin/powerd` — `0x14888` splash/framework-ready check always returns 1
  (`mov r0,#1; bx lr`), so Exit → Sleep / auto-suspend work without the Amazon
  framework

User store (`/mnt/us`, always writable):

- `/mnt/us/koreader/koreader.sh` — skip pillow disable LIPC
- `/mnt/us/koreader/patches/2-kindle-{home,quick-settings,frontlight-sysfs,exit-reboot}.lua`
- `/mnt/us/koreader/settings.reader.lua`, `settings/gestures.lua`
- `/mnt/us/koreader/frontend/ui/elements/{filemanager,reader}_menu_order.lua`
  — `"terminal"` added (optional/legacy from kTerm experiments)
- `/mnt/us/KinAMP/KinAMP` — Bluetooth button patch
- `/mnt/us/KinAMP/bt_menu.lua`, `bt_menu.sh` — GTK picker
- `/mnt/us/documents/kinamp.sh` — KOReader-aware wrapper
- `/mnt/us/frontlight.conf` — saved `warmth brightness`
- `/mnt/us/music/testing/test_{left,right}_channel.wav` — test tones
- `/mnt/us/documents/KOReader.sh.sdr`, `kTerm.sdr` moved to backup (history
  cleanup); `history.lua` trimmed

## Backups on device

| File | Backup |
|---|---|
| `/mnt/us/koreader/koreader.sh` | `/mnt/us/koreader/koreader.sh.bak-fastboot` |
| `/mnt/us/koreader/patches/*` | `/var/local/koreader-ux-backup/patches/` |
| `/mnt/us/koreader/settings.reader.lua` | `/var/local/koreader-ux-backup/settings.reader.lua`, `settings.reader.lua.bak` |
| `/mnt/us/koreader/settings/gestures.lua` | `/var/local/koreader-ux-backup/settings/`, `/var/local/koreader-ux-backup/gestures/` |
| `/mnt/us/koreader/history.lua` | `/var/local/koreader-ux-backup/history.lua` |
| `/etc/upstart/x.conf` | `/etc/upstart/x.conf.bak-ondemand` |
| `/etc/upstart/system_setup_after_shpm.conf` | `/etc/upstart/system_setup_after_shpm.conf.bak-nojobman` |
| `/etc/upstart/koreader.conf` | `/etc/upstart/koreader.conf.bak-*` (several iterations), `/mnt/us/backups/koreader.conf.pre-port22` |
| `/etc/upstart/jobman_recovery.conf` | `/etc/upstart/jobman_recovery.conf.disabled` |
| `/var/local/system/motd` | `/var/local/koreader-ux-backup/motd.bak` (stock NOTICE banner) |
| `/usr/bin/audiomgrd` | `/mnt/us/audiomgrd.orig`, `/var/local/koreader-ux-backup/audiomgrd.orig` |
| `/usr/lib/libbluetooth.so` | `/mnt/us/libbluetooth.so.orig`, `/var/local/koreader-ux-backup/libbluetooth.so.orig` |
| `/usr/bin/powerd` | `/mnt/us/backups/powerd.orig` |
| `/mnt/us/KinAMP/KinAMP` | `/mnt/us/KinAMP/KinAMP.bak-bt` |
| `/mnt/us/documents/kinamp.sh` | `/mnt/us/documents/kinamp.sh.bak`, `kinamp.sh.bak-ondemand` |
| `/mnt/us/documents/kTerm.sh` | `/mnt/us/documents/kTerm.sh.bak`, `kTerm.sh.bak-ondemand` |
| `/mnt/us/koreader/patches/2-kindle-exit-reboot.lua` | `.bak-before-poweroff` |

Patched copies kept for re-copying:
`/mnt/us/audiomgrd.stereo`, `/mnt/us/libbluetooth.so.stereo3`,
`/var/local/koreader-ux-backup/libbluetooth.so.stereo3`.

## Recovery / rollback

Always `mntroot rw` before restoring rootfs files; `sync` afterwards.

### Restore stock binaries (Bluetooth audio)

```sh
mntroot rw
cp /mnt/us/audiomgrd.orig /usr/bin/audiomgrd
cp /mnt/us/libbluetooth.so.orig /usr/lib/libbluetooth.so
sync
/sbin/stop acsbtfd; /sbin/stop btmanagerd; /sbin/stop audiomgrd
sleep 2
/sbin/start btmanagerd; /sbin/start acsbtfd; /sbin/start audiomgrd
```

(Re-applying the stereo patches: copy `/mnt/us/audiomgrd.stereo` and
`/mnt/us/libbluetooth.so.stereo3` instead, or run `tools/patch_binaries.py` on
fresh stock dumps.)

### Restore stock `powerd` (sleep / power button)

```sh
mntroot rw
cp /mnt/us/backups/powerd.orig /usr/bin/powerd
sync
reboot
```

(Stock `powerd` ignores the power button while the Amazon framework is stopped;
only restore this if you want to undo the sleep fix — see
`10-sleep-and-powerd.md`.)

### Restore KinAMP

```sh
cp /mnt/us/KinAMP/KinAMP.bak-bt /mnt/us/KinAMP/KinAMP
```

(Then the Bluetooth button will call pillow again and can hang when pillow is
stopped; remove or keep `bt_menu.*` as desired.)

### Restore KOReader patches/settings

```sh
cp -a /var/local/koreader-ux-backup/patches/. /mnt/us/koreader/patches/   # or remove 2-kindle-*.lua
cp /mnt/us/koreader/koreader.sh.bak-fastboot /mnt/us/koreader/koreader.sh
cp /var/local/koreader-ux-backup/settings.reader.lua /mnt/us/koreader/settings.reader.lua
cp /var/local/koreader-ux-backup/gestures.lua /mnt/us/koreader/settings/gestures.lua
```

(Check backup directory contents first; some backups may be pre-edit vs
post-edit iterations.)

### Restore boot hook / X behavior / motd / jobman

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

### Restore `kinamp.sh`

```sh
cp /mnt/us/documents/kinamp.sh.bak /mnt/us/documents/kinamp.sh
```

### If Wi-Fi/SSH is flaky

Around X/KinAMP sessions Wi-Fi can drop for 20–60 s. Retry port 22 with
`nc -w1 -G1 <kindle-ip> 22`; `ping` often loses packets even when SSH works.

## Debug logs

- `/tmp/kinamp_run.log` — KinAMP GUI/startkinamp output
- `/tmp/kinamp_bt.log` — `bt_menu.lua` log
- `/tmp/sshd-koreader.err` — dropbear output
- `/tmp/x.err` — X/lxinit output
- `/var/log/messages` — system/Bluetooth/audio daemon logs (grep `btmanagerd`,
  `audiomgrd`, `acsbtfd`, `KinAMP`)
- `dmesg` / `/var/log/messages` for kernel/bt events
