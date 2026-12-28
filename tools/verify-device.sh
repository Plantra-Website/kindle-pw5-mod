#!/bin/sh
# verify-device.sh - read-only health check for the modded Kindle PW5.
#
# Run from the Mac/host over SSH:
#   KINDLE_HOST=root@<kindle-ip> tools/verify-device.sh
#   tools/verify-device.sh root@<kindle-ip> [port]
#
# It checks MD5s, boot/fallback state, rootfs mount, zram swap, Bluetooth
# daemons, display settings, scoped waveform files and the active waveform.
# Exit status is 0 only when every check passes.

HOST="${1:-${KINDLE_HOST:-}}"
PORT="${2:-${KINDLE_PORT:-22}}"
if [ -z "$HOST" ]; then
  echo "usage: KINDLE_HOST=root@<kindle-ip> $0 [user@host] [port]" >&2
  exit 2
fi

SSH_OPTS="-o ConnectTimeout=6"
# shellcheck disable=SC2086
ssh $SSH_OPTS -p "$PORT" "$HOST" 'sh -s' <<'REMOTE'
PASS=0
FAIL=0
pass() { echo "PASS  $*"; PASS=$((PASS + 1)); }
fail() { echo "FAIL  $*"; FAIL=$((FAIL + 1)); }
info() { echo "INFO  $*"; }

md5_file() {
  if [ ! -f "$1" ]; then
    fail "missing file: $1"
    return 1
  fi
  got=$(md5sum "$1" 2>/dev/null | awk '{print $1}')
  if [ "$got" = "$2" ]; then
    pass "md5 $1"
  else
    fail "md5 $1: got ${got:-none}, expected $2"
  fi
}

echo "== identity =="
info "host=$(hostname 2>/dev/null) date=$(date '+%Y-%m-%d %H:%M:%S')"
info "uptime=$(cut -d' ' -f1 /proc/uptime 2>/dev/null)s"
[ -f /etc/prettyversion.txt ] && info "firmware=$(head -1 /etc/prettyversion.txt 2>/dev/null)"
info "kernel=$(uname -r 2>/dev/null)"

echo "== boot / fallback state =="
if pidof reader.lua >/dev/null 2>&1; then pass "reader.lua running"; else fail "reader.lua not running"; fi
if initctl status koreader 2>/dev/null | grep -q 'start/running'; then
  pass "koreader upstart task running"
else
  fail "koreader upstart task not start/running"
fi
if pidof powerd >/dev/null 2>&1; then pass "powerd running"; else fail "powerd not running"; fi
for proc in Xorg awesome blanket mesquite; do
  if pidof "$proc" >/dev/null 2>&1; then
    fail "$proc running (expected normal KOReader, no X/stock UI)"
  else
    pass "$proc not running"
  fi
done
if [ -f /var/tmp/koreader_ready ]; then pass "/var/tmp/koreader_ready present"; else fail "/var/tmp/koreader_ready missing"; fi
for flag in /mnt/us/boot-stock /mnt/us/disable-mods /var/tmp/koreader_stock_mode; do
  if [ -e "$flag" ]; then fail "unexpected fallback flag: $flag"; else pass "no $flag"; fi
done

echo "== rootfs / motd =="
rootfs_opts=$(awk '$2 == "/" {print $4; exit}' /proc/mounts 2>/dev/null)
case ",$rootfs_opts," in
  *,rw,*) pass "rootfs mounted rw" ;;
  *) fail "rootfs not rw: ${rootfs_opts:-unknown}" ;;
esac
motd_size=$(wc -c < /etc/motd 2>/dev/null | tr -d ' ')
if [ "$motd_size" = "0" ]; then pass "motd empty"; else fail "motd size ${motd_size:-?} (expected 0)"; fi

echo "== swap / memory =="
zram_kb=$(awk '$1 == "/dev/zram0" {print $3; exit}' /proc/swaps 2>/dev/null)
if [ -n "$zram_kb" ] && [ "$zram_kb" -ge 500000 ] 2>/dev/null; then
  pass "zram swap active (${zram_kb} kB)"
else
  fail "zram swap missing/small: ${zram_kb:-none} kB"
fi
zram_disksize=$(cat /sys/block/zram0/disksize 2>/dev/null)
if [ "$zram_disksize" = "536870912" ]; then
  pass "zram disksize 512 MiB"
else
  fail "zram disksize ${zram_disksize:-unknown} (expected 536870912)"
fi
swappiness=$(cat /proc/sys/vm/swappiness 2>/dev/null)
if [ "$swappiness" = "60" ]; then pass "vm.swappiness 60"; else fail "vm.swappiness ${swappiness:-unknown} (expected 60)"; fi
info "meminfo: $(grep -E '^(MemTotal|MemAvailable):' /proc/meminfo 2>/dev/null | tr '\n' ' ')"

echo "== daemons =="
for daemon in btmanagerd acsbtfd wmt_service audiomgrd; do
  if pidof "$daemon" >/dev/null 2>&1; then
    pass "daemon $daemon running"
  else
    fail "daemon $daemon not running"
  fi
done
if [ -f /var/tmp/battery-log.pid ] && kill -0 "$(cat /var/tmp/battery-log.pid 2>/dev/null)" 2>/dev/null; then
  pass "battery logger running"
else
  fail "battery logger not running"
fi
if [ -s /mnt/us/battery-log.csv ]; then
  pass "battery log present"
else
  fail "battery log missing/empty"
fi

echo "== display / waveform =="
bpp=$(cat /sys/class/graphics/fb0/bits_per_pixel 2>/dev/null)
if [ "$bpp" = "8" ]; then pass "framebuffer 8 bpp"; else fail "framebuffer ${bpp:-unknown} bpp (expected 8)"; fi
wf_name=$(cat /proc/eink/waveform/human_version 2>/dev/null)
if [ "$wf_name" = "400_B158_HLD801_ED068KC5C6_TC" ]; then
  pass "waveform version $wf_name"
else
  fail "waveform version ${wf_name:-unknown}"
fi
temp=$(cat /proc/hwtcon/temp 2>/dev/null)
info "hwtcon temp: ${temp:-unavailable}"
active_wf=$(dmesg 2>/dev/null | sed -n 's/.*reload waveform file \(.*\) done.*/\1/p' | tail -1)
case "$active_wf" in
  */400_B158_koreader.wbf|*/400_B158_koreader.bin.gz) pass "active waveform profile: KOReader ($active_wf)" ;;
  "") fail "no active waveform reload found in dmesg" ;;
  *) fail "active waveform profile: ${active_wf}" ;;
esac
last_wf_log=$(grep 'waveform: loaded' /mnt/us/koreader-boot.log 2>/dev/null | tail -1)
info "last boot-log waveform line: ${last_wf_log:-none}"

echo "== input / LIPC / boot trim =="
cur=$(grep -n 'Current time:' /mnt/us/koreader/crash.log 2>/dev/null | tail -1 | cut -d: -f1)
if [ -n "$cur" ]; then
  ep=$(awk -v s="$cur" 'NR > s && /Polling for input events returned an error: 32/{c++} END{print c+0}' /mnt/us/koreader/crash.log 2>/dev/null)
  if [ "$ep" = "0" ]; then pass "no EPIPE input busy-loop warnings since last boot"; else fail "EPIPE input warnings since last boot: $ep"; fi
else
  fail "crash.log missing Current time boot marker"
fi
if [ -f /var/tmp/lipc-wait-event.log ] && grep -q 'waited=' /var/tmp/lipc-wait-event.log 2>/dev/null; then
  pass "LIPC wait shim ran ($(tail -1 /var/tmp/lipc-wait-event.log 2>/dev/null))"
else
  fail "LIPC wait shim log missing"
fi
fw=$(head -1 /etc/prettyversion.txt 2>/dev/null)
seeded=$(cat /var/local/mesquite/.koreader-seeded 2>/dev/null)
if [ -n "$fw" ] && [ "$seeded" = "$fw" ] && [ -f /var/local/mesquite/start.sh ] && [ -f /var/local/mesquite/store/config.xml ] && [ -f /var/local/mesquite/store/store.js ]; then
  pass "mesquite seed marker/key files valid"
else
  fail "mesquite seed marker/key files invalid (fw=${fw:-?}, seeded=${seeded:-missing})"
fi
missing_plugins=""
for p in calibre cloudstorage exporter hello japanese newsdownloader opds qrclipboard vocabbuilder wallabag; do
  grep -q "\[\"$p\"\] = true" /mnt/us/koreader/settings.reader.lua 2>/dev/null || missing_plugins="$missing_plugins $p"
done
if [ -z "$missing_plugins" ]; then pass "trimmed stock plugins disabled"; else fail "plugins not disabled:$missing_plugins"; fi

echo "== MD5s =="
md5_file /usr/bin/powerd f9dbdfc482afc5acc9541ed1ec05b2da
md5_file /usr/bin/audiomgrd 3255f775a1c65a9b1f9e151a81d1a3b0
md5_file /usr/lib/libbluetooth.so 54bc2242507b184920c31b714af77e74
md5_file /mnt/us/KinAMP/KinAMP f4b815242d3765537d020550dd70ffcb
md5_file /mnt/us/koreader/koreader.sh af4febae25f52e5891e4553cf89b5350
md5_file /mnt/us/koreader/bin/lipc-wait-event 9d8b3ebbc0be06d9cca6fc119c634ef1
md5_file /mnt/us/koreader/hot-cache-libs.sh 2d1a2d998238b82ed229133914fa3f01
md5_file /mnt/us/koreader/patches/1-kindle-frontlight-sysfs.lua 2fe2796d4d0c1a1fb7ac5da336ed5b5a
md5_file /mnt/us/koreader/patches/2-kindle-boot-ready.lua d7d2170fdce340bd66cfee3190c41c64
md5_file /mnt/us/koreader/patches/2-kindle-home.lua fcee92e1378284fd013853d4dafca82f
md5_file /mnt/us/koreader/patches/2-kindle-quick-settings.lua 97fed237f12c0a44899b2a1d8e57f799
md5_file /mnt/us/koreader/patches/kindle-quicksettings-impl.lua 00266e3542ec6e9399b9e03b064a7f88
md5_file /mnt/us/koreader/plugins/kinamp.koplugin/main.lua b328cf3091fd1bebac1313d930940b69
md5_file /mnt/us/browser112/eink_tune.so a2aaefed8031405774d21b05c65d638d
md5_file /mnt/us/browser112/chrome112.sh 2471b0d0221ce925fd6b762576fcf243
md5_file /mnt/us/browser112/browser112.sh 22ab3d8794b2cb8548eb7b06ffe34091
md5_file /mnt/us/browser112/waveform_profile.sh 7755c6f9d07958fd435ed64344e63cbf
md5_file /mnt/us/browser112/400_B158_browser.bin.gz 4ce3349d74cdfec68896a662bacef844
md5_file /mnt/us/browser112/400_B158_koreader.bin.gz 357285fbf7a01c13a33e545c7db7de2a
md5_file /mnt/us/browser112/400_B158_stock.bin.gz 9d31c37a4cf7bb355f497b0a480fddf3
md5_file /etc/upstart/koreader.conf 40c4f49171a9edbdd70c3b981a548295
md5_file /etc/upstart/koreader-early-stop.conf 963a7ca808c113bebf18373c70327881
md5_file /etc/upstart/appmgrd.conf 63745c6de6794be4a03d05ab7ff35db7
md5_file /etc/upstart/x.conf b153c2b52fb93bbabc61e32845d98d04
md5_file /etc/upstart/bootguard.conf a4a09273ef38e6f01f15e4ef15d7d5bc
md5_file /etc/upstart/system.conf c3fc7c04b68c3e8bf53044cd45c88c95
md5_file /etc/upstart/zram_setup.conf 3b6471f7f0ab5309ab40755fbedd516a
md5_file /etc/upstart/userstore_common_utils 27706dd5e307cdb359c074dede402fde
md5_file /mnt/us/battery-log.sh 334bc2cab98be7cb85defe30ac926d20
md5_file /etc/upstart/battery-log.conf e744666c0ed48afdb4cd70b27283d5c3

echo "== summary =="
echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
REMOTE
