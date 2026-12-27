#!/bin/sh
# Launch the Bluetooth device picker on the current X display.
export DISPLAY="${DISPLAY:-:0}"
exec /mnt/us/koreader/luajit /mnt/us/KinAMP/bt_menu.lua >>/tmp/kinamp_bt.log 2>&1
