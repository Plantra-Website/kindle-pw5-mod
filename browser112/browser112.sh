#!/bin/sh
# KOReader-aware launcher for Chromium 112.  If KOReader is running, stop it,
# load the scoped browser waveform, start the on-demand X server, run Chrome +
# on-screen keyboard, then restore the KOReader waveform and return to KOReader
# when Chrome exits.

# Mount the browser chroot image lazily so boot does not wait for loop/ext4 setup.
R=/var/local/browser112
if [ -f /mnt/us/browser112.img ]; then
  mkdir -p "$R"
  mountpoint -q "$R" || mount -t ext4 -o loop,rw,noatime /mnt/us/browser112.img "$R" 2>/dev/null
fi

if pidof reader.lua >/dev/null 2>&1; then
  setsid /bin/sh -c '
    cleanup() {
      killall -9 matchbox-keyboard matchbox-keyboar chromium-browser chromium-browse chrome_crashpad 2>/dev/null
      /sbin/stop x >/dev/null 2>&1
      sleep 2
      echo 8 > /sys/class/graphics/fb0/bits_per_pixel 2>/dev/null
      /bin/sh /mnt/us/browser112/waveform_profile.sh koreader >/dev/null 2>&1
      /sbin/start koreader >/dev/null 2>&1
    }
    trap cleanup EXIT
    trap "exit 0" INT TERM HUP
    usleep 300000
    /sbin/stop koreader 2>/dev/null
    killall reader.lua 2>/dev/null
    killall luajit 2>/dev/null
    sleep 1
    /bin/sh /mnt/us/browser112/waveform_profile.sh browser >/dev/null 2>&1
    if ! pidof Xorg >/dev/null 2>&1; then
      /sbin/start x >/dev/null 2>&1
      n=0
      while [ $n -lt 40 ] && ! pidof Xorg >/dev/null 2>&1; do n=$((n+1)); usleep 500000; done
      sleep 3
    fi
    /sbin/stop lab126_gui 2>/dev/null
    DISPLAY=:0 /bin/sh /mnt/us/browser112/chrome112.sh >>/tmp/chrome112_run.log 2>&1
    sleep 1
    exit 0
  ' >/dev/null 2>&1 </dev/null &
  exit 0
fi
DISPLAY=:0 /bin/sh /mnt/us/browser112/chrome112.sh
