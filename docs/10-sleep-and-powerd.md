# 10 — Sleep / auto-suspend and the `powerd` splash check

**In plain English:** With the Amazon framework disabled, the power button was ignored because the power daemon thought the boot splash was still showing. A one-instruction binary patch tells it the splash is cleared, restoring manual sleep, auto-suspend and wake.

**Risk:** medium — patches the system power daemon; keep the stock backup and test suspend/resume.

## In this document
- **10.1** Summary and symptom — what failed
- **10.2** Root cause and patch — why powerd ignored the button and the fix
- **10.3** Verified suspend and auto-suspend — suspend/resume flow and wake alarms
- **10.4** Reference — recovery
- **10.5** Battery/thermal logging and CPU governors — logger script and measurements

## 10.1 Summary and symptom

### 10.1.1 Symptom

With the Amazon framework stopped, KOReader's **Exit → Sleep** did nothing, and
sending the power-button LIPC property manually was ignored. `/var/log/messages`
showed on every attempt:

```
powerd[...]: I def:pbprop:powerButton=1s:set powerButton
powerd[...]: I def:pbisplash::Splash screen is on.  Ignoring power button
```

`powerd_test -s` stayed in `Active`; `goingToScreenSaver` was never emitted.

## 10.2 Root cause and patch

`powerd`'s splash/framework-ready helper at file/VA offset **`0x14888`** only
returns "splash cleared" when both of these LIPC properties are reachable:

1. `com.lab126.kaf` / `frameworkStarted` (via kdb keys
   `system/daemon/powerd/KAF_NAME` + `KAF_FRAMEWORK_STARTED`) returns an int.
2. `com.lab126.blanket` / `load` (via kdb keys `BLANKET_NAME` +
   `BLANKET_LOAD`) returns a string that does not contain `splash`.

With the framework stopped, neither `com.lab126.kaf` nor
`com.lab126.blanket` exists on D-Bus/LIPC. The first `LipcGetIntProperty` call
fails, the helper returns 0, and `powerd` believes the boot splash is still on
forever — so it ignores `powerButton` (and KOReader's `toggleSuspend()`, which
uses that same property). The `bootSplashCleanup` event does **not** clear this
state.

### 10.2.1 Fix: patch `/usr/bin/powerd`

Replace the helper at `0x14888` with `return 1` ("splash cleared"):

| | Bytes | Meaning |
|---|---|---|
| Stock (`0x14888`) | `90 11 9f e5 0d c0 a0 e1 ...` | `ldr r1, [pc, #0x190]` / `mov r12, sp` ... |
| Patched | `01 00 a0 e3 1e ff 2f e1` | `mov r0, #1` / `bx lr` |

| | MD5 |
|---|---|
| Stock `/usr/bin/powerd` | `9d18603a3fd714f4143741e1fdcb522a` |
| Patched `/usr/bin/powerd` | `f9dbdfc482afc5acc9541ed1ec05b2da` |

Offline patcher (same script as the Bluetooth/KinAMP patches):

```sh
python3 tools/patch_binaries.py --powerd /path/to/stock/powerd --outdir out/
cp out/powerd /mnt/us/backups/powerd.patched   # then install below
```

On-device apply (keep the stock backup first):

```sh
mntroot rw
cp /usr/bin/powerd /mnt/us/backups/powerd.orig
printf '\001\000\240\343\036\377\057\341' | dd of=/usr/bin/powerd bs=1 seek=$((0x14888)) conv=notrunc
sync
md5sum /usr/bin/powerd    # expect f9dbdfc482afc5acc9541ed1ec05b2da
reboot
```

Reboot after installing the patched `powerd`; a full cold boot is the cleanest
way to reload it (powerd is managed by upstart).

## 10.3 Verified suspend/resume and auto-suspend

Triggered with `lipc-set-prop -i com.lab126.powerd powerButton 1` (the same
thing KOReader's `KindlePowerD:toggleSuspend()` does for both Exit → Sleep and
auto-suspend), with an idle KOReader running:

1. `powerd` state `Active` → `Screen Saver` (~59 s remaining, `t2_timeout=60`).
   `goingToScreenSaver fparam=2` is emitted; KOReader shows its screensaver and
   logs `Inhibiting user input`.
2. `powerd` state `Ready to suspend`; event `readyToSuspend fparam=8`; after
   ~54 s it logs `suspending` (`fparam=mem`) and `handle_suspend`.
3. Kernel: `PM: suspend entry ... Suspending system (mem)` → device sleeps.
4. Short **power-button press** wakes it:
   `PM: suspend exit`, `outOfSuspend::System out of suspend`,
   `wakeupFromSuspend fparam=163`, `outOfScreenSaver fparam=1`.
5. KOReader logs `Restoring user input handling`; screen redraws, frontlight
   sysfs brightness is restored (e.g. `fp9966-bl1/brightness = 1804`), Wi-Fi is
   back (SSH reachable again), and `btmanagerd`, `acsbtfd`, `wmt_service`,
   `audiomgrd` are all still alive. `powerd_test -s` returns to `Active`.

### 10.3.1 Auto-suspend and wake alarms

- `settings.reader.lua` keeps `auto_suspend_timeout_seconds = 600` (10 min).
  KOReader's AutoSuspend plugin resets `powerd`'s t1 timeout every 4 min via
  `touchScreenSaverTimeout` (powerd logs `t1TimerReset`) and calls
  `UIManager:suspend()` at the timeout → same `powerButton=1` path above.
- `autoshutdown_timeout_seconds = 259200` (3 days) registers KOReader's
  `WakeupMgr` RTC task; during `ReadyToSuspend`, KOReader sends the
  `com.lab126.powerd rtcWakeup` LIPC property, and `powerd` programs the BCM/PMIC
  RTC in `handle_suspend`.
- Do **not** rely on writing `/sys/class/rtc/rtc0/wakealarm` directly: `powerd`
  overwrites it at `handle_suspend` from its own wake-up policy/client
  (`I def:handle_suspend:setting rtc wakeup time:...`). Use KOReader's
  WakeupMgr or the `rtcWakeup` LIPC property for a scheduled wake.
- `Exit → Sleep` and auto-suspend both work; power button wakes the device.

## 10.4 Reference: recovery

To undo the fix, restore stock `powerd` and reboot using the procedure in
`docs/14-recovery-and-rollback.md` section 14.4.2. Note that stock `powerd`
ignores the power button while the Amazon framework is stopped.

## 10.5 Battery/thermal logging and CPU governors

### 10.5.1 Logger

`/mnt/us/battery-log.sh` (repo: `device/mnt/us/battery-log.sh`) is started by
`/etc/upstart/battery-log.conf` on `mounted_userstore and started powerd`. It
appends one CSV row every 300 s (`BATTERY_LOG_INTERVAL`) to
`/mnt/us/battery-log.csv`; `battery-log.sh once` writes a single sample and
`battery-log.sh show` prints the log.

Columns: timestamp/epoch, `/proc/uptime`, `suspend_s` (wall time since boot minus
`/proc/uptime`), battery percent/status/voltage/current/temp/charge/cycle, CPU/AP/
PCB/APC/hwtcon temperatures + hwtcon zone, CPU governors and current
frequencies, load averages, `MemAvailable` and swap used. The daemon lives in
`/var/tmp/battery-log.pid`.

### 10.5.2 CPU governor measurements (2026-12-27)

Available governors on both CPUs: `schedplus interactive ondemand userspace
powersave performance`. The stock boot value is `performance` (set by
`system.conf`). Benchmark: 100M-iteration LuaJIT loop, 3 runs per governor;
idle frequency read after 2 s. Device was charging at 90% (so this is not a
discharge-current measurement).

| Governor | Idle freq CPU0/CPU1 | 100M loop (3 runs) | Notes |
|---|---|---|---|
| `performance` | 1000 / 1000 MHz | 0.82 s | current boot default |
| `interactive` | 1000 / 1000 MHz | 0.82 s | stays high at idle |
| `ondemand` | 600 / 833 MHz | 0.82–0.83 s | scales up under load |
| `schedplus` | 733 / 733 MHz | 0.82 s | scales up under load |
| `powersave` | 600 / 600 MHz | 1.36–1.37 s | ~1.65× slower |

`ondemand` and `schedplus` lower idle frequency without slowing this CPU
benchmark; `powersave` does slow it. Boot stays on `performance` until an
unplugged battery-drain + KOReader reading-snappiness comparison is done. To
test a runtime change:

```sh
for p in /sys/devices/system/cpu/cpufreq/policy*; do echo ondemand > "$p/scaling_governor"; done
```
