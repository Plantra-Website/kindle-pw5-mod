# 05 — KinAMP Bluetooth device picker (`bt_menu`)

**In plain English:** KinAMP's Bluetooth button opens a small GTK dialog listing paired devices so you can connect/disconnect a headset without the stopped Amazon pairing wizard.

**Risk:** low — user-space Lua/shell files and the KinAMP launcher patch; no new system binaries.

## In this document
- **5.1** What this does — overview and files
- **5.2** How `bt_menu` works — GTK/Pango setup, window layer, LIPC and UI flow
- **5.3** Testing the picker — on-device checks
- **5.4** Reference — switching behavior and caveats

## 5.1 What this does

KinAMP's Bluetooth button now launches a small GTK2 dialog instead of calling
the stopped `com.lab126.pillow` pairing wizard. Files live in `/mnt/us/KinAMP/`:

- `bt_menu.sh`
- `bt_menu.lua`
- `KinAMP` patched to call `system("sh /mnt/us/KinAMP/bt_menu.sh ...")` (see
  `docs/04-on-demand-x-and-kinamp.md` section 4.3)

## 5.2 How `bt_menu` works

### 5.2.1 `bt_menu.sh`

```sh
#!/bin/sh
# Launch the Bluetooth device picker on the current X display.
export DISPLAY="${DISPLAY:-:0}"
exec /mnt/us/koreader/luajit /mnt/us/KinAMP/bt_menu.lua >>/tmp/kinamp_bt.log 2>&1
```

### 5.2.2 `bt_menu.lua`

A standalone LuaJIT script using KOReader's `luajit` and `libopenlipclua` plus
**GTK2 via FFI** (the Kindle ships `libgtk-x11-2.0.so.0` and friends for the
Amazon GUI). Full file in `device/mnt/us/KinAMP/bt_menu.lua`.

#### 5.2.2.1 GTK/Pango setup (important on Kindle)

The script sets `package.cpath` to include `/mnt/us/koreader/common` and
`/mnt/us/koreader/libs`, then **preloads these libraries globally** before
loading GTK:

```lua
ffi.load("/usr/lib/libgdk-x11-2.0.so.0", true)
ffi.load("/usr/lib/libpango-1.0.so.0", true)
ffi.load("/usr/lib/libpangocairo-1.0.so.0", true)
ffi.load("/usr/lib/libcairo.so.2", true)
ffi.load("/usr/lib/libfontconfig.so.1", true)
ffi.load("/usr/lib/libfreetype.so.6", true)
local gtk = ffi.load("/usr/lib/libgtk-x11-2.0.so.0", true)
local gobj = ffi.load("/usr/lib/libgobject-2.0.so.0", true)
```

Without those preloads, GTK's lazy Pango/fontconfig init segfaults when loaded
from LuaJIT FFI (verified on-device). Keep them in this order before
`gtk_window_new`.

#### 5.2.2.2 Window title / layer

```lua
gtk.gtk_window_set_title(win, "L:D_N:dialog_ID:com.kbarni.kinamp.bt")
```

Kindle's `awesome` window manager only shows/manages windows whose title is a
lab126 layer name (`L:...`). Without the `L:` prefix the dialog exists but is
hidden and blanket's white background covers KinAMP. `D_N:dialog` is the dialog
layer. Window is 900×640, centered, keep-above, modal-ish.

#### 5.2.2.3 LIPC properties used

Bluetooth service: `com.lab126.btfd`

| Need | LIPC call | Notes |
|---|---|---|
| Radio state | `get_int_property(h, BTFD, "BTstate")` | e.g. 1=on, 2=connected/transition |
| Paired devices | `access_hash_property(h, BTFD, "ListPaired", ha_in)` | Hash array; entries have `bd_name`, `bd_address`, `is_connected` (1/0) |
| Turn radio on | `set_string_property(h, BTFD, "BTenable", "1:1")` | Shown only if `BTstate == 0` |
| Connect | `set_string_property(h, BTFD, "Connect", "<BD_ADDR>")` | Button for a disconnected device |
| Disconnect | `set_string_property(h, BTFD, "Disconnect", "<BD_ADDR>")` | Button for the connected device |

Important: the property is **`ListPaired`**, not `ListPairedDevices`
(`ListPairedDevices` is not registered and errors out). The hash entry field
names (`bd_address`, `bd_name`, `is_connected`) come from the Lua hash-array
table conversion; `bt_menu.lua` tolerates missing fields.

#### 5.2.2.4 UI/logic

- Reads radio state and paired list before creating the window.
- Header: "Bluetooth" + subtitle "Connected: <name>" / "Paired devices" /
  "Bluetooth is off".
- Lists connected device first (bold with `● ... — Connected`), then others
  sorted by name. Each device is a 760×96 GTK button.
- Clicking a button sets `chosen` action and quits the GTK main loop; after
  `gtk_main()` returns the action (connect/disconnect/turn on) runs via LIPC.
- "Close" button and window destroy signal exit cleanly.
- Signal callbacks are created with `ffi.cast("void (*)(void *, void *)",
  function() ... end)` and stored in a `keep` table so LuaJIT GC doesn't free
  them while GTK holds the pointer (`g_signal_connect_data`).
- All logging goes to stderr → `/tmp/kinamp_bt.log` (lines prefixed `bt_menu:`).
  Useful when debugging: `starting`, `gtk_init ok`, `lipc ok`,
  `radio=... devices=...`, `window shown`, `Connect <mac> → ...`.

## 5.3 Testing the picker

With KOReader running and KinAMP open (X running on `DISPLAY=:0`):

```sh
# From SSH:
DISPLAY=:0 xwininfo -root -tree | grep -i 'com.kbarni.kinamp'
cat /tmp/kinamp_bt.log

# Screenshot X display:
DISPLAY=:0 xwd -root -silent | ... (convert to png on host)
```

Window expected: title `L:D_N:dialog_ID:com.kbarni.kinamp.bt`. If you see a
blanket white screen or no dialog, check (1) the `L:` title prefix, (2) the
Pango preloads, (3) `/tmp/kinamp_bt.log`.

From SSH you can also test LIPC directly:

```sh
lipc-set-prop -s com.lab126.btfd Connect AA:BB:CC:DD:EE:FF
lipc-set-prop -s com.lab126.btfd Disconnect AA:BB:CC:DD:EE:FF
lipc-get-prop -i com.lab126.btfd BTstate
```

Devices paired during testing: WH-CH720N, JBL Charge 5, MPOW-059
(auto-reconnect may try one of the others first; repeat Connect or turn BT
off/on if needed).

## 5.4 Reference: LIPC, switching behavior and caveats

### 5.4.1 Bluetooth device switching behavior

KinAMP/KOReader Bluetooth connection handling on FW 5.17.1.0.3:

- `kinamp_bt.lua` `armKeepalive` leaves an already-on radio and active link
  alone instead of power-cycling it (btfd has no `ensureBTconnection` property;
  `BTenable 0:1` did not reach state 0).
- `kinamp_bt.lua` / `bt_menu.lua`: btfd refuses to connect a second A2DP device
  while another is connected, so Connect first disconnects any other connected
  device, waits, then sends `Connect <MAC>`.
- Verified: disconnect WH-CH720N → Connect JBL Charge 5 → `BTstate=2`,
  `BTconnectedDevName=JBL Charge 5`, `bt_a2dp_hw:start_audio_datapath` and
  `BTIF_MEDIA_START_AA_TX` logged, stream playing.

### 5.4.2 Caveats

- The picker only lists already-paired devices; there is no discovery/pairing
  UI (that stays in the stock Kindle Bluetooth settings if ever needed).
- It relies on X being up; it is launched from KinAMP, which runs inside the
  on-demand X session.
- `bt_menu.lua` needs `/mnt/us/koreader/libopenlipclua` (KOReader libs) and GTK2
  present; tested against FW 5.17.1.0.3 only.
