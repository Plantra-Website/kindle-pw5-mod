# 03 — Frontlight (sysfs) and Exit → Power off / Reboot

**In plain English:** With the Amazon framework stopped, the frontlight is driven directly through sysfs and KOReader's Exit menu gets working Power off (with a blank screen) and Reboot actions.

**Risk:** low — only KOReader patch files and saved frontlight state; no system binaries.

## In this document
- **3.1** When to use this and ownership — when this applies and what owns the fix
- **3.2** Frontlight via sysfs — how brightness/warmth are read and written
- **3.3** Exit → Power off / Reboot — screen blank and reboot handling
- **3.4** Reference — persistence, testing and backup notes

## 3.1 When to use this and ownership

Use this doc when the frontlight is wrong or Exit lacks Power off/Reboot while the Amazon framework is stopped. Both fixes are user-space KOReader Lua patches loaded from the patches directory; no rootfs binary is modified. To disable a patch, rename its `.lua` file (see `docs/02-koreader-ux.md` section 2.1) or restore the backups in `docs/14-recovery-and-rollback.md` section 14.4.4.

## 3.2 Frontlight: `1-kindle-frontlight-sysfs.lua`

Problem: with the Amazon framework stopped, `powerd`'s `flIntensity` /
`currentAmberLevel` LIPC properties no longer reliably reach the PW5 `fp9966`
LED controller. KOReader's stock Kindle powerd code would also try to restore a
saved/static value at startup and could reset the light to 50%/50%.

The patch makes **sysfs the source of truth**:

| Purpose | Sysfs path |
|---|---|
| Frontlight brightness | `/sys/class/backlight/fp9966-bl1/brightness` |
| Warmth / natural light | `/sys/class/backlight/fp9966-bl0/brightness` |
| Max brightness | `.../fp9966-bl1/max_brightness` |
| Max warmth | `.../fp9966-bl0/max_brightness` |

What it overrides in `device/mnt/us/koreader/patches/1-kindle-frontlight-sysfs.lua`
(`KindlePowerD`). It is a priority-`1-` early patch and requires only
`device/kindle/powerd` (not `device`), so it installs before `reader.lua` calls
`require("device")` / `BasePowerD:new()`; initial frontlight init therefore uses
sysfs and does not need powerd LIPC at boot:

- `frontlightIntensityHW()` — reads the **actual sysfs brightness** and converts
  it to KOReader's native `fl_intensity` range using the sysfs `max_brightness`
  (fallback 2047 if missing).
- `setIntensityHW(intensity)` — writes the scaled value straight to
  `fp9966-bl1/brightness`; also mirrors the LIPC `com.lab126.powerd flIntensity`
  when a lipc handle exists; updates state via `_decideFrontlightState()`;
  persists to `/mnt/us/frontlight.conf`.
- `frontlightWarmthHW()` / `setWarmthHW(warmth)` — same for
  `fp9966-bl0/brightness` and `currentAmberLevel`.

## 3.3 Exit → Power off / Reboot: `2-kindle-exit-reboot.lua`

On Kindle, KOReader normally disables poweroff/reboot (`Device.canPowerOff()` /
`Device.canReboot()` false and the UIManager handlers are no-ops). The patch:

- Enables `Device.canReboot` / `Device.canPowerOff` (returns `true`).
- `Device.reboot()`: `sync` then `/sbin/reboot`.
- `Device.powerOff()`: `sync`, then clears the e-ink screen with FBInk so the
  last KOReader page/status is not left visible when the device is off, then
  `/sbin/poweroff`:

  ```lua
  os.execute("if [ -x /var/tmp/fbink ]; then /var/tmp/fbink -q -k -w; else /mnt/us/koreader/fbink -q -k -w; fi 2>/dev/null")
  os.execute("/sbin/poweroff")
  ```

  `fbink -q -k -w`: quiet, clear screen (white) — gives an empty blank display
  after poweroff.
- Rebinds `UIManager.event_handlers.Reboot` and `.PowerOff` to confirmation
  dialogs that call `UIManager:reboot_action` / `UIManager:poweroff_action`
  (the stock handlers had been bound when the capability flags were false).

Backup of the pre-poweroff version of this patch:
`/mnt/us/koreader/patches/2-kindle-exit-reboot.lua.bak-before-poweroff`
(also present in `device/.../patches/`).

Note: verify the screen-blank behavior on your unit; FBInk path/fallback and
`/sbin/poweroff` path are PW5 firmware specific.

## 3.4 Reference: persistence, testing and backup

Persistence:

- File `/mnt/us/frontlight.conf` contains `"<warmth> <brightness>\n"` in sysfs
  raw units (e.g. `0 0` = both off, or `0 1876` = warmth 0, brightness 1876).
  The patch does not force a startup value; whatever is in sysfs stays until
  changed.
- It is written only when a slider change alters the values; the patch does
  **not** restore or force any value at KOReader startup. Whatever is in sysfs
  stays there until changed.
- Guard `is_our_device(self)` checks
  `self.fl_intensity_files[1] == "/sys/class/backlight/fp9966-bl1/brightness"`,
  so other Kindle models keep stock behavior. (Fixed 2026-12-27: the earlier
  singular `self.fl_intensity_file` check was always false on this KOReader
  version, making the patch fall back to LIPC; see `docs/01-fast-boot-and-ssh.md`
  section 1.5.)

Test: open Quick settings (top-right corner tap) or the frontlight dialog, drag
brightness/warmth, verify `/sys/class/backlight/fp9966-bl{1,0}/brightness` and
`/mnt/us/frontlight.conf` change; reboot and confirm the light value was not
reset by KOReader.
