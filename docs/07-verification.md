# 07 — Verification checklist

Status reflects what was tested during the original work; items marked
"verify on your unit" are implemented but worth re-checking after any change.
Files changed, backups and rollback procedures are in
`docs/14-recovery-and-rollback.md`.

### SSH / boot

- [x] Root SSH on port 22 works early after boot:
  `ssh -p 22 root@<kindle-ip>` (replace with the Kindle's DHCP address).
- [x] Login output is clean (no NOTICE/ERROR banner; `wc -c /etc/motd` == 0).
- [x] After reboot: `reader.lua` running at ~20–21 s uptime, no `Xorg`/`awesome`.
      Original snapshot `MemAvailable` ≈ 223 MB; current 2026-12-27 idle check
      (KOReader running, no X) measured ~351 MB available (varies with state).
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
      `docs/10-sleep-and-powerd.md`). Auto-suspend is enabled (`600` s) with the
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

### Browser / e-ink cleanup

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
- [x] Optimized waveform profiles generated under `/mnt/us/browser112/`
      (`400_B158_browser.bin.gz`, `400_B158_koreader.bin.gz`,
      `400_B158_stock.bin.gz`) and reload-tested; production still uses stock
      waveform until boot/browser profile switching is wired.
- [x] Original `/mnt/wfm` partition untouched; original waveform reload verified.

## Debug logs

- `/tmp/kinamp_run.log` — KinAMP GUI/startkinamp output
- `/tmp/kinamp_bt.log` — `bt_menu.lua` log
- `/tmp/sshd-koreader.err` — dropbear output
- `/tmp/x.err` — X/lxinit output
- `/var/log/messages` — system/Bluetooth/audio daemon logs (grep `btmanagerd`,
  `audiomgrd`, `acsbtfd`, `KinAMP`)
- `dmesg` / `/var/log/messages` for kernel/bt events
