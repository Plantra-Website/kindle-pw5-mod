#!/bin/sh
# Run Chromium 112 (Ubuntu 18.04 armhf chroot) on the current X display.
R=/var/local/browser112
export DISPLAY="${DISPLAY:-:0}"

# Mount the browser chroot image lazily if launched directly (normally done by browser112.sh).
mkdir -p "$R"
if [ -f /mnt/us/browser112.img ]; then
  mountpoint -q "$R" || mount -t ext4 -o loop,rw,noatime /mnt/us/browser112.img "$R" 2>/dev/null
fi

killall -9 chromium-browser chromium-browse chrome_crashpad 2>/dev/null
killall -9 matchbox-keyboard matchbox-keyboar 2>/dev/null

# Make sure the chroot has the mounts it needs on every launch.
mkdir -p "$R/tmp/.X11-unix" "$R/mnt/us" "$R/proc" "$R/sys" "$R/dev" "$R/root/chrome-profile" "$R/root/.config"
mountpoint -q "$R/proc" || mount -t proc proc "$R/proc" 2>/dev/null
mountpoint -q "$R/sys"  || mount -t sysfs sys "$R/sys" 2>/dev/null
mountpoint -q "$R/dev"  || mount --bind /dev "$R/dev" 2>/dev/null
mountpoint -q "$R/tmp/.X11-unix" || mount --bind /tmp/.X11-unix "$R/tmp/.X11-unix" 2>/dev/null
mountpoint -q "$R/mnt/us" || mount --bind /mnt/us "$R/mnt/us" 2>/dev/null
cp /etc/resolv.conf "$R/etc/resolv.conf" 2>/dev/null

[ -e "$R/root/Downloads" ] || ln -s /mnt/us/documents/Downloads "$R/root/Downloads"
[ -d /mnt/us/documents/Downloads ] || mkdir -p /mnt/us/documents/Downloads

# On-screen keyboard for touch input, run as a daemon so it can be toggled.
# kb_toggle.lua shows a floating "KB" button (bottom-right above the keyboard)
# that sends _MB_IM_INVOKER_COMMAND Toggle to the keyboard daemon.
chroot "$R" /bin/bash -c 'export DISPLAY=:0 HOME=/root LANG=C.UTF-8 LC_ALL=C.UTF-8; exec /usr/bin/matchbox-keyboard --daemon' >/tmp/mb112.log 2>&1 &
MBPID=$!
usleep 800000
DISPLAY=:0 /mnt/us/koreader/luajit /mnt/us/browser112/kb_toggle.lua >/tmp/kbtoggle.log 2>&1 &
KBPID=$!
sleep 1

# Chromium is killed with SIGKILL when the session ends (no window close button on
# the Kindle X setup), so its profile is left marked "Crashed" and the next
# launch shows the "Restore pages?" bubble. Reset that flag before launch.
PREF="$R/root/chrome-profile/Default/Preferences"
[ -f "$PREF" ] && sed -i 's/"exit_type":"Crashed"/"exit_type":"Normal"/' "$PREF" 2>/dev/null

URL="${BROWSER112_URL:-https://www.google.com}"
chroot "$R" /bin/bash -c "export DISPLAY=:0 HOME=/root LANG=C.UTF-8 LC_ALL=C.UTF-8 XDG_RUNTIME_DIR=/tmp; exec /usr/bin/chromium-browser \
  --test-type --no-sandbox --no-zygote --disable-gpu --disable-gpu-compositing --disable-dev-shm-usage \
  --user-data-dir=/root/chrome-profile --password-store=basic \
  --force-device-scale-factor=2 --window-position=0,0 --window-size=618,824 \
  --no-first-run --no-default-browser-check \
  --disable-background-networking --disable-component-update --disable-default-apps \
  --disable-sync --disable-extensions --disable-breakpad --disable-crash-reporter \
  --disable-infobars --disable-notifications --disable-session-crashed-bubble --hide-crash-restore-bubble \
  --disable-translate --disable-smooth-scrolling \
  --disable-lcd-text --disable-font-subpixel-positioning \
  --force-color-profile=generic-rgb --enable-low-end-device-mode \
  --renderer-process-limit=1 --js-flags='--max-old-space-size=128' \
  --disable-features=Translate,BackForwardCache,InterestFeedContentSuggestions,MediaRouter,OptimizationHints,AutofillServerCommunication,CalculateNativeWinOcclusion,SpareRendererForSitePerProcess,IsolateOrigins,site-per-process \
  '$URL'" >/tmp/chrome112.log 2>&1 &
CPID=$!

# Kindle awesome only layers windows whose title is a lab126 layer name, and
# Chromium rewrites its title on every page change. Keep renaming it to the
# application layer so it stays above blanket's white blankwindow.
(
  while kill -0 "$CPID" 2>/dev/null; do
    chroot "$R" /bin/bash -c 'export DISPLAY=:0; for w in $(xdotool search --onlyvisible --name Chromium 2>/dev/null); do xdotool set_window --name L:A_N:application_PC:T_ID:com.lab126.browser $w 2>/dev/null; done' 2>/dev/null
    usleep 500000
  done
) &
WATCH=$!

wait $CPID
kill "$WATCH" 2>/dev/null
kill "$KBPID" 2>/dev/null
kill "$MBPID" 2>/dev/null
killall -9 matchbox-keyboard matchbox-keyboar 2>/dev/null
killall -9 chromium-browser chromium-browse 2>/dev/null
killall -9 chrome_crashpad 2>/dev/null
exit 0
