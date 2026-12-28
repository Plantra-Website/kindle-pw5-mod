# 07 — Verification checklist

**In plain English:** Use this checklist after any change to confirm boot, SSH, KOReader, KinAMP, Bluetooth audio, browser cleanup and logs still behave as expected. Full restore commands live in a separate recovery document.

**Risk:** low — this document is a verification checklist; most checks are read-only.

## In this document
- **7.1** How to use this checklist — status legend and links
- **7.2** SSH / boot — early access and boot behavior
- **7.3** KOReader UX — Home, Quick settings, frontlight, power/sleep
- **7.4** KinAMP / X — on-demand X and Bluetooth picker
- **7.5** Bluetooth stereo — mixer/PCM fields and listening tones
- **7.6** Browser / e-ink / boot fallback — cleanup, profiles, popup fix, watchdog flags
- **7.7** Debug logs — where to look when something fails

## 7.1 How to use this checklist

Status reflects what was tested during the original work; items marked
"verify on your unit" are implemented but worth re-checking after any change.
Run `KINDLE_HOST=root@<kindle-ip> tools/verify-device.sh` for the automated
read-only stack check (MD5s, boot/fallback flags, swap, daemons, display and
profiles) before walking through the manual items below. Files changed, backups
and rollback procedures are in `docs/14-recovery-and-rollback.md` sections
14.2–14.4.

## 7.2 SSH / boot

- [x] Root SSH on port 22 works early after boot:
  `ssh -p 22 root@<kindle-ip>` (replace with the Kindle's DHCP address).
- [x] **Debug-only check:** this unit's rootfs stays writable across reboots
      (`grep ' / ' /proc/mounts` shows `/dev/root` `rw`; `system.conf` uses
      `mount -o rw,remount /` under `#Mounting root RO`, section 1.2.4).
      Normal installs should keep stock read-only rootfs and use `mntroot rw`.
- [x] Login output is clean (no NOTICE/ERROR banner; `wc -c /etc/motd` == 0).
- [x] After reboot: `reader.lua` Lua init starts ~11 s uptime; plugins finish
      ~17.5–19 s; `/var/tmp/koreader_ready` writes ~19–20 s after the first
      full-screen UI is shown + 1 s settle (last clean boot 19.2 s; actual
      UI-ready marker; varies ~±1–2 s with stock boot contention); no
      `Xorg`/`awesome`, `powerd` running.
- [x] No EPIPE input busy loop: after the last `Current time` entry in
      `/mnt/us/koreader/crash.log` there are no `Broken pipe` warnings; the
      fake event generator child (`reader.lua`) and `/usr/bin/lipc-wait-event`
      are running, and `/var/tmp/lipc-wait-event.log` shows the shim waited
      for LIPC (typically 5–20 × 200 ms) before exec'ing the real helper.
- [x] Ten unused stock plugins are disabled in `settings.reader.lua`
      (`calibre cloudstorage exporter hello japanese newsdownloader opds
      qrclipboard vocabbuilder wallabag`); re-enable per-plugin if needed.
- [x] Mesquite seed marker `/var/local/mesquite/.koreader-seeded` matches the
      first line of `/etc/prettyversion.txt` and key files exist, so appmgrd
      skips the per-boot overlay copy.
      Original snapshot `MemAvailable` ≈ 223 MB; current 2026-12-27 idle check
      (KOReader running, no X) measured ~351 MB available (varies with state).
- [x] `jobman` recovery prompt/log gone.
- [x] Bluetooth daemons alive after boot (`pidof btmanagerd acsbtfd audiomgrd`;
      `wmt_service` in process list).
- [x] Battery/thermal logger daemon running (`/var/tmp/battery-log.pid`) and
      `/mnt/us/battery-log.csv` has header + rows; `battery-log.sh once` appends.

Useful checks from SSH:

```sh
uptime
initctl list | grep -E '^(x |koreader |system_setup|jobman|lab126_gui|framework )'
pidof reader.lua Xorg KinAMP btmanagerd acsbtfd audiomgrd
grep -E 'MemFree|MemAvailable' /proc/meminfo
ls -l /etc/upstart/*.disabled
```

## 7.3 KOReader UX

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
      `docs/10-sleep-and-powerd.md` sections 10.2–10.3). Auto-suspend is
      enabled (`600` s) with the patched `powerd`; KOReader resets powerd's t1
      timer every 4 min.

## 7.4 KinAMP / X

- [x] Opening `kinamp.sh` from KOReader stops KOReader, starts X, launches
      KinAMP; closing KinAMP stops X and brings KOReader back.
- [x] KinAMP Bluetooth button does not freeze; opens the GTK picker
      (`xwininfo -root -tree` shows `L:D_N:dialog_ID:com.kbarni.kinamp.bt`;
      `xwd -root` screenshot showed it).
- [x] Picker Connect/Disconnect LIPC actions work (verify on your unit with
      your headset; direct `lipc-set-prop ... Connect <MAC>` verified during
      investigation).

## 7.5 Bluetooth stereo

- [x] `audiomgrd` logs `OutputDataTrans:r 48000 n 2` and mixer playOut ring has
      L/R separation.
- [x] `libbluetooth` runtime shows `sampling_freq=48000 num_channel=2
      bit_per_sample=16`, SBC `channels=2 mode=2`.
- [x] Left-only 440 Hz test WAV plays only in the left ear; right-only only in
      the right ear (WH-CH720N).
- [x] `verify_bt_stereo.lua` reports `OK: stereo PCM feeding configured`.

## 7.6 Browser / e-ink cleanup

- [x] Browser launch from KOReader starts Chromium on the on-demand Y8 X
      session; closing returns to KOReader with 8 bpp restored.
- [x] `/etc/upstart/x.conf` preloads `/mnt/us/browser112/eink_tune.so` and sets
      `EINK_TUNE_WAVE_PARTIAL=6`, `EINK_TUNE_MIN_AREA=100000`,
      `EINK_TUNE_IDLE_WAVE=2`, `EINK_TUNE_IDLE_FULL=1`,
      `EINK_TUNE_IDLE_UMODE=1`.
- [x] `chrome112.sh` includes `--hide-crash-restore-bubble` and resets profile
      `exit_type` from `Crashed` to `Normal` before launch; confirm the
      restore-pages popup stays gone on your next normal launch.
- [x] `eink_tune` idle/union cleanup issues one full-panel GC16 `umode=1` pass;
      paused video frame + tab bar clean in tests. Active video periodic cleanup
      stays partial AUTO on the video rect (no full-screen flashes).
- [x] Scoped waveform profiles under `/mnt/us/browser112/`
      (`400_B158_browser.bin.gz`, `400_B158_koreader.bin.gz`,
      `400_B158_stock.bin.gz`) load through `waveform_profile.sh`; boot log/dmesg
      confirm reload completion.
- [x] Normal boot loads the KOReader profile; browser launch loads the browser
      profile before X/Chromium and restores KOReader on exit; one-shot
      `boot-stock`/stock mode loads the stock profile; a missing browser profile
      falls back to stock and logs it.
- [ ] Visual KOReader page-turn check with the 8-frame profile and zone 7↔8
      temperature drift check (current test was zone 8 at 26 °C; zone 7 reload
      was verified earlier).
- [x] Original `/mnt/wfm` partition untouched; original/stock rollback copy
      exists.
- [x] Boot coordinator normal boot writes `normal boot` + `KOReader ready` to
      `/mnt/us/koreader-boot.log`; `/var/tmp/koreader_ready` exists while
      KOReader is running.
- [x] Missing `reader.lua`: preflight logs `resume_stock_inplace: KOReader files
      missing`, starts stock X in the same boot (no reboot), and `KPPMainApp`
      maps after the usual blank/white delay; restoring `reader.lua` and
      rebooting returns to KOReader.
- [x] Failing `reader.lua`: watchdog logs `KOReader not ready` +
      `resume_stock_inplace: KOReader startup failed or timed out`, stock UI
      maps in the same boot with no extra reboot.
- [x] One-shot `/mnt/us/boot-stock`: next boot enters stock UI (framework/
      lab126_gui/X running, no reader.lua), consumes the flag, and a normal
      reboot returns to KOReader.
- [x] Post-ready `reader.lua` kill exits without the shutdown marker, sets the
      one-shot flag, and boots stock UI.
- [x] Shutdown-marker hook path: writing `/var/tmp/koreader_shutdown` then
      killing `reader.lua` logs `KOReader exited with shutdown marker ... not
      setting stock flag`, leaves `/mnt/us/boot-stock` absent, and the next
      reboot returns to KOReader.
- [x] Persistent `/mnt/us/disable-mods` enters stock mode every boot; removing
      it and rebooting restores KOReader.
- [x] Stock fallback/stock mode shows a blank/white screen for roughly 1–2
      minutes before `KPPMainApp` maps; verify with the X window check, not
      only `Xorg`/`cvm` processes.
- [ ] Optional Jobman hand-off and actual interactive Reboot/Power off menu
      click are not exercised in automated tests; verify on a device with Jobman
      installed / from the UI.

## 7.7 Debug logs

- `/tmp/kinamp_run.log` — KinAMP GUI/startkinamp output
- `/tmp/kinamp_bt.log` — `bt_menu.lua` log
- `/tmp/sshd-koreader.err` — dropbear output
- `/tmp/x.err` — X/lxinit output
- `/var/log/messages` — system/Bluetooth/audio daemon logs (grep `btmanagerd`,
  `audiomgrd`, `acsbtfd`, `KinAMP`)
- `dmesg` / `/var/log/messages` for kernel/bt events
