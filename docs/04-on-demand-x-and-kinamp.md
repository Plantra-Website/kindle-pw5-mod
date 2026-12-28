# 04 — On-demand X and launching KinAMP from KOReader

**In plain English:** X starts only when KinAMP or the browser is opened from KOReader, and closing the app stops X and returns to KOReader. KinAMP's Bluetooth button is redirected from the stopped Amazon pairing UI to a small GTK picker.

**Risk:** medium — includes a binary patch to KinAMP plus a wrapper around its launcher; keep the stock binary backup.

## In this document
- **4.1** When to use this and requirements — launch scenarios, files and logs
- **4.2** On-demand X and the `kinamp.sh` wrapper — how launch/exit works
- **4.3** KinAMP Bluetooth button patch — why and what changes
- **4.4** Reference — window-title requirement and patch bytes

## 4.1 When to use this and requirements

Use this doc when changing how KinAMP launches from KOReader or when the KinAMP Bluetooth button misbehaves. It relies on the `kinamp.sh` wrapper, the stock KinAMP backup (`KinAMP.bak-bt`), and the `bt_menu` picker files; logs land in `/tmp/kinamp_run.log` and `/tmp/kinamp_bt.log`.

## 4.2 On-demand X and the `kinamp.sh` wrapper

### 4.2.1 X only when asked

`/etc/upstart/x.conf` starts on the custom event `manual_x` instead of
`x_should_start` (see `docs/01-fast-boot-and-ssh.md` section 1.2.2):

```sh
/sbin/start x     # start lxinit/blanket/Xorg/awesome on DISPLAY=:0
/sbin/stop x      # post-stop kills Xorg, awesome, blanket
```

At normal boot nothing starts X, so KOReader has the framebuffer and the system
keeps more RAM. The Amazon `lab126_gui` home is also stopped by the
`koreader.conf` RAM-saver loop, so X is only used for X apps (KinAMP, etc.).

### 4.2.2 KOReader-aware `kinamp.sh` wrapper

The normal Kindle booklet `/mnt/us/documents/kinamp.sh` was wrapped so opening
it from KOReader stops KOReader, starts X on demand, runs KinAMP, and when
KinAMP exits stops X and starts KOReader again.

Full wrapper head (file also in `device/mnt/us/documents/kinamp.sh`; the rest of
the file is the original Kindle booklet header with the base64 icon and ends in
`cd /mnt/us/KinAMP` / `./startkinamp.sh`):

```sh
#!/bin/sh
# --- KOReader-aware launch (added) ---
if [ -n "$KOREADER_DIR" ]; then
  setsid /bin/sh -c '
    sleep 0.3
    /sbin/stop koreader 2>/dev/null
    killall reader.lua 2>/dev/null
    killall luajit 2>/dev/null
    sleep 1
    if ! pidof Xorg >/dev/null 2>&1; then
      /sbin/start x >/dev/null 2>&1
      n=0
      while [ $n -lt 40 ] && ! pidof Xorg >/dev/null 2>&1; do n=$((n+1)); usleep 500000; done
      sleep 2
    fi
    /sbin/stop lab126_gui 2>/dev/null
    cd /mnt/us/KinAMP && DISPLAY=:0 ./startkinamp.sh >>/tmp/kinamp_run.log 2>&1
    sleep 1
    /sbin/stop x >/dev/null 2>&1
    sleep 1
    /sbin/start koreader >/dev/null 2>&1
  ' >/dev/null 2>&1 &
  exit 0
fi
```

Behavior:

- Detaches with `setsid`, stops KOReader (`/sbin/stop koreader`, kills
  `reader.lua`/`luajit`), starts X if not already running (waits up to 20 s for
  `Xorg`), stops `lab126_gui`.
- Runs `/mnt/us/KinAMP/startkinamp.sh` on `DISPLAY=:0`; log at
  `/tmp/kinamp_run.log`.
- When KinAMP exits: `sleep 1`, `/sbin/stop x`, `sleep 1`,
  `/sbin/start koreader`. X does not stay running in the background.
- Backups of earlier versions: `/mnt/us/documents/kinamp.sh.bak` and
  `kinamp.sh.bak-ondemand`. (`kTerm.sh` got a similar wrapper from earlier
  experiments but is not used.)

`startkinamp.sh` (stock, in `device/mnt/us/KinAMP/startkinamp.sh`) picks the
right binary/libs (`libs_hf` for hard-float armhf, `KinAMP`/`KinAMP-gst` based on
installed GStreamer), sets `LD_LIBRARY_PATH`, does
`lipc-set-prop -s com.lab126.btfd BTenable 0:1`, and runs the GTK `KinAMP`.
Exit code 10/11 can hand off playback to `KinAMP-minimal --music/--radio`.

## 4.3 KinAMP Bluetooth button binary patch

Problem: the stock KinAMP Bluetooth button invokes the Kindle `pillow` pairing
wizard over LIPC. With `pillow` stopped (RAM saver), the call hangs and freezes
KinAMP/the device.

Fix: replace the button handler in the KinAMP binary with a tiny Thumb routine
that calls `system()` (PLT entry at `0x16dc4`) to run
`sh /mnt/us/KinAMP/bt_menu.sh >/dev/null 2>&1 &` and returns.

## 4.4 Reference: patch bytes and window-title requirement

### 4.4.1 Patch bytes and reproduction

- Binary: `/mnt/us/KinAMP/KinAMP` (911024 bytes)
- Stock md5: `9b5a05bf72a038882a7dfb7cf9fb07bd` (backup
  `/mnt/us/KinAMP/KinAMP.bak-bt`)
- Patched md5: `f4b815242d3765537d020550dd70ffcb`
- Patch offset: `0x86a0`, 74 bytes (replaces `on_bluetooth_clicked` at
  `0x86a0`; bytes `0x86a2..0x86e9` change, `0x86a0..0x86a1` stay `10 b5`
  (`push {r4,lr}`)).

Thumb snippet source (`patches/kinamp_bt_snippet.S`):

```asm
.syntax unified
.thumb
.text
.global _start
.thumb_func
_start:
    push {r4, lr}
    adr r0, cmd
    ldr r3, sysaddr
    blx r3
    pop {r4, pc}
    .balign 4
sysaddr:
    .word 0x00016dc4
cmd:
    .asciz "sh /mnt/us/KinAMP/bt_menu.sh >/dev/null 2>&1 &"
```

Patched bytes at `0x86a0` (hex, 74 bytes):

```
10b503a0014b984710bd00bfc46d0100
7368202f6d6e742f75732f4b696e414d502f62745f6d656e752e7368203e2f6465762f6e756c6c20323e2631
0000000000000000000000000000
```

(`c4 6d 01 00` is the little-endian `0x00016dc4`; the rest is the command
string with NUL padding.)

Reproduce offline with `tools/patch_binaries.py --kinamp <stock-KinAMP>` and
copy the result to `/mnt/us/KinAMP/KinAMP`. Keep `KinAMP.bak-bt` on the device.

### 4.4.2 Window title requirement

KinAMP's GTK window is titled with a lab126 layer name:

```
L:A_N:application_PC:T_ID:com.kbarni.kinamp
```

Kindle's `awesome` only manages/raises windows whose title matches the `L:`
layer convention. Without the `L:` prefix a window is hidden and blanket's
white background covers the app. This is also why the Bluetooth picker window
must use `L:D_N:dialog_ID:com.kbarni.kinamp.bt` (see `docs/05-bluetooth-picker.md`
section 5.2.2.2).
