# 08 — Investigation log / dead ends (useful lead for the next person)

**In plain English:** A historical record of the dead ends, surprising failures and lessons from building this setup, grouped by topic. It is reference/history rather than a how-to guide.

**Risk:** low — historical reference only; do not follow old experiments as instructions.

## In this document
- **8.1** How to use this log — scope vs current-state docs
- **8.2** Boot / upstart — boot-chain findings
- **8.3** On-demand X / KinAMP — window and launch lessons
- **8.4** Frontlight / poweroff — sysfs and screen-clear findings
- **8.5** Bluetooth stereo — root-cause investigation trail
- **8.6** Sleep / powerd pbisplash — suspend debugging
- **8.7** Home/History stale entry + KinAMP logo — cleanup trail
- **8.8** Lessons — distilled takeaways

## 8.1 How to use this log

Use this log to avoid repeating failed approaches. It is chronological within
each topic and does not replace current-state docs (topic docs) or verified
checks (`docs/07-verification.md`).

## 8.2 Boot / upstart

- The jailbroken device had `USBNetwork` (USB Ethernet) and KOReader; early
  attempts used serial/USB shell, then dropbear on `:3333` and `:3344`.
- Two SSH jobs fought over ports and autostart (`koreader-ssh.conf`,
  `koreader-sshd.conf`, KOReader's own SSH plugin on 3333). Final: disable both
  upstart jobs, turn KOReader SSH plugin autostart off, run one keep-alive
  dropbear from the `koreader.conf` hook on port **3344** (later switched to the default port **22**; the iptables rule and `dropbear -p` were updated together).
- `/etc/motd` (symlink to `/var/local/system/motd`) contained the stock
  NOTICE/ERROR rootfs banner which appeared as a popup/extra login output.
  Emptied; original backed up.
- `jobman_recovery` was a third-party boot helper that monitored input for
  10 s ("[Jobman] Recovery job running... / Monitoring all input events for 10
  seconds") and logged boot counts. It slowed boot and owned the transition
  from `system_setup` to `system_setup_after_shpm`/`lab126`. Disabled it by
  renaming; restored the dependency `start on started system_setup` in
  `system_setup_after_shpm.conf`.
- Earlier attempts tuned jobman's `seq 1 10`/boot-count thresholds instead of
  disabling it; those edits are superseded by `.disabled`.
- Boot splash: KOReader can unload blanket/splash, but waiting on blanket LIPC
  calls can block. Final: stub splash functions in `/etc/upstart/splash`
  (and `splash.conf` loop becomes harmless), plus the `x.conf` manual start so
  blanket/X never load at boot.
- `koreader.sh`'s `disableEnablePillow` LIPC call could block ~10 s because
  pillow was already stopped by the hook; skipped it (`koreader.sh.bak-fastboot`).
- Earlier boot hooks (`rewrite_hook.sh`, `aggressive*.sh`, etc.) started
  KOReader on `started lab126_gui`, stopped `framework`, `pillow`, `kb` and
  Amazon bloat after 20 s, and originally also stopped Bluetooth. Final hook
  starts much earlier (`mounted_userstore and started powerd and loaded_touch
  and display_ready`), keeps a repeated RAM-saver loop, and keeps
  `btmanagerd`/`acsbtfd`/`wmt_service`/`audiomgrd` alive.
- Do not use `eips --help` (hangs on this device). BusyBox `ps -o` is not
  supported; read `/proc/<pid>/comm`/`stat` or use `pidof`.

## 8.3 On-demand X / KinAMP

- Stock `x.conf` (`start on x_should_start`) started lxinit/blanket/Xorg/awesome
  ~22 s into boot, stealing the framebuffer/white blanket from KOReader. Final:
  `start on manual_x`; X only starts when `kinamp.sh` wrapper calls
  `/sbin/start x`; it is stopped after KinAMP exits.
- The `kinamp.sh` wrapper detects `$KOREADER_DIR` (launched from KOReader),
  kills reader.lua/luajit, starts X, stops `lab126_gui`, runs
  `startkinamp.sh`, then stops X and restarts `koreader` service.
- KinAMP's window title must be a lab126 layer name
  (`L:A_N:application_PC:T_ID:com.kbarni.kinamp`); otherwise awesome hides it
  under blanket.
- Stock KinAMP Bluetooth button uses `com.lab126.pillow` pairing wizard; with
  pillow stopped the LIPC call hangs and freezes KinAMP/device. Patched the
  binary to call `system("sh .../bt_menu.sh &")` instead.
- First picker attempt as GTK via LuaJIT FFI segfaulted in Pango/fontconfig;
  fixed by preloading gdk/pango/pangocairo/cairo/fontconfig/freetype globally
  before loading GTK. Window was initially invisible/white because the title
  lacked the `L:` prefix; setting
  `L:D_N:dialog_ID:com.kbarni.kinamp.bt` made awesome show it.
- The correct LIPC property for paired devices is `ListPaired` (hash array
  argument via `access_hash_property`); `ListPairedDevices` is not registered.

## 8.4 Frontlight / poweroff

- With the framework stopped, `powerd` LIPC properties (`flIntensity`,
  `currentAmberLevel`) no longer reliably change the fp9966 LED, and KOReader's
  stock startup restore could force a static 50%/50% or old value.
- Final: patch `KindlePowerD` methods to read/write
  `/sys/class/backlight/fp9966-bl{1,0}/brightness` directly, using sysfs as
  truth, saving `warmth brightness` to `/mnt/us/frontlight.conf` on changes,
  with no startup restore.
- Poweroff initially left the last KOReader status page visible on e-ink after
  `/sbin/poweroff`; added `fbink -q -k -w` (clear to white) before poweroff.

## 8.5 Bluetooth stereo

- First observed: even left-only WAV played in both ears. Initial hypothesis was
  KinAMP/mixer output mono.
- Found `audiomgrd` `Mixer_OutputDataTrans` forcing 1 channel at `0x5edc`;
  patched to 2 (`mov r2,#2`). Verified logs
  `OutputDataTrans:r 48000 n 2 ss 2:blk 7680 max 9600`, mixer `Add Record ...
  t playOut r 48000 c 2`, and the mixer playOut / UIPC raw buffer had proper L/R
  separation for test tones.
- Then a mistaken attempt patched `libbluetooth.so` defaults to mono; reverted
  to stock (`5607a4...`). SBC channel-mode mapping clarified:
  Mono `0x08`, Dual `0x04`, Stereo `0x02`, Joint `0x01`. Stock default was
  Joint Stereo; forced plain Stereo at `0xde770` (`ldrb r2,[r10,#0xa]` →
  `mov r2,#2`), producing `libbluetooth.stereo2` (`1ef162e4...`), yet audio was
  still in both ears.
- Memory snapshots of `btmanagerd` during left-only playback showed:
  - raw UIPC at libbluetooth base + `0x205550` + `0x968`:
    `(-147, 0, -94, 0, -40, 0, 13, 0, 67, 0, ...)` — correct left-only stereo.
  - at `+0xb68` (`bta_av_sbc_up_sample` destination) and `+0x80` (feed copy):
    `(-147, -147, 0, 0, -94, -94, 0, 0, ...)` — left channel duplicated into
    L+R with zero-stuffed frames.
- Static analysis of `btif_media_aa_read_feeding` (`0xdd044`): it compares input
  sampling freq (`F+0x1c`, 48000) to codec rate and SBC channels (`F+0x3e`, 2)
  to PCM feeding `num_channel` (`F+0x1e`, observed **1**). Mismatch forced the
  upsampler path and `bta_av_sbc_init_up_sample(..., channels=1)` selected
  `bta_av_sbc_up_sample_16m` (`0x896d4`), which duplicates each mono sample into
  both output channels (zero-stuffing). That was the actual both-ears bug.
- Traced the `num_channel=1` back to `btif_a2dp_setup_codec` (`0xdbf94`):
  `0xdbfe8: mov r3,#1; strh r3,[r11,#-88]` (local codec/PCM info struct at
  offset +4 = num_channel). Changed `mov r3,#1` to `mov r3,#2`
  (`0130a0e3` → `0230a0e3`). That intermediate two-patch build had md5
  `57a97331bccddd3f78bc35408207c492` (backed up as
  `libbluetooth.so.stereo3-numch2`). The final build reverts the optional SBC
  mode force and keeps only `0xdbfe8`; final md5
  `54bc2242507b184920c31b714af77e74` (see `docs/06-bluetooth-stereo.md` section 6.4.1).
- After fixing `num_channel=2`, runtime showed PCM feeding 48 kHz/2ch/16-bit and
  SBC channels=2/mode=2. Listening test confirmed left-only tone only in the left
  ear (and right-only in right ear) — "it works :D".

## 8.6 Sleep / powerd pbisplash

- Exit → Sleep was a no-op while the framework was stopped; `powerd` logged
  `I def:pbisplash::Splash screen is on.  Ignoring power button` for every
  `powerButton` LIPC set. `bootSplashCleanup` did not clear it.
- Disassembly of `/usr/bin/powerd` showed the helper at `0x14888` queries
  `com.lab126.kaf frameworkStarted` and `com.lab126.blanket load` via kdb names
  `KAF_NAME`/`KAF_FRAMEWORK_STARTED`/`BLANKET_NAME`/`BLANKET_LOAD`; with those
  LIPC sources absent the check always fails. The earlier idea that KOReader's
  auto-suspend itself was the problem was wrong.
- Binary-patched `powerd` at `0x14888` to `mov r0,#1; bx lr` (return "splash
  cleared"). Verified full `Active → Screen Saver → Ready to suspend → kernel
  mem suspend` and wake via short power press; KOReader redrew, frontlight/Wi-Fi/
  Bluetooth daemons stayed up. Re-enabled KOReader `auto_suspend_timeout_seconds
  = 600`; its AutoSuspend plugin resets powerd's t1 every 4 min
  (`t1TimerReset`).
- A direct write to `/sys/class/rtc/rtc0/wakealarm` was overwritten by powerd at
  `handle_suspend`; scheduled wake must go through KOReader's WakeupMgr /
  `com.lab126.powerd rtcWakeup` LIPC property.
- Do not restart KOReader by backgrounding `/sbin/start koreader` immediately
  after `killall reader.lua` while the old upstart job is still stopping; wait
  for `initctl status koreader` to show `stop/waiting` (or reboot) instead. A
  racing restart during testing caused an unexpected reboot.

## 8.7 Home/History stale entry + KinAMP logo

- History/Home showed `/mnt/us/koreader-backup-v2024.11.tar` even though the
  file had been moved to `/mnt/us/backups/`. The entry was still in
  `/mnt/us/koreader/history.lua`; KOReader's CoverBrowser had cached a 380x380
  cover for it in `settings/bookinfo_cache.sqlite3` from when the tar existed
  (apparently an image from the KOReader backup archive, the KinAMP mark). Its
  mosaic code still paints a cached cover for `file_deleted` entries, so the
  logo stuck around.
- Fix: removed the stale `.tar`/`kinamp.sh` entries from `history.lua` (keeping
  a backup at `/mnt/us/backups/history.lua.pre-clean-20261227`), and extended
  `2-kindle-home.lua` to hide missing files plus archive extensions and to
  override `FileManager:onHome` so the 2026.07 house button reopens History.
- The earlier `FileManager:goHome` override alone was a no-op on KOReader
  2026.07.1 because `FileManager:onHome` calls `file_chooser:goHome()` directly.

## 8.8 Lessons

- Verify binary md5s before and after every patch; as a general habit keep
  stock copies in two locations (current backup locations are listed in
  `docs/14-recovery-and-rollback.md` section 14.3).
- Runtime `/proc/<pid>/mem` snapshots plus a LuaJIT helper are very effective
  on this locked-down device (no gdb needed).
- Test audio with left-only and right-only tones, not just "does sound play".
- Bluetooth stack restart sequence after replacing libs:
  stop `acsbtfd`, `btmanagerd`, `audiomgrd`; start `btmanagerd`, `acsbtfd`,
  `audiomgrd`; reconnect with LIPC `Connect <MAC>`.
- When X/KinAMP runs, Wi-Fi/SSH can be flaky for 20–60 s; be patient/retry.
