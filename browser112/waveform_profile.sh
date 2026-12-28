#!/bin/sh
# Load a scoped PW5 waveform profile through the hwtcon runtime reload path.
# Usage: waveform_profile.sh browser|koreader|stock
# Falls back to the unmodified stock profile on a missing file or reload error.
# Logs decisions to /mnt/us/koreader-boot.log (timestamped like the boot hook).

LOG=/mnt/us/koreader-boot.log
log() { echo "$(date '+%Y-%m-%d %H:%M:%S') waveform: $*" >> "$LOG" 2>/dev/null; }

profile="$1"
case "$profile" in
  browser)  file=/mnt/us/browser112/400_B158_browser.bin.gz ;;
  koreader) file=/mnt/us/browser112/400_B158_koreader.bin.gz ;;
  stock)    file=/mnt/us/browser112/400_B158_stock.bin.gz ;;
  *) log "invalid profile '$profile'"; exit 2 ;;
esac

load_profile() {
  [ -f "$1" ] || return 1
  [ -w /proc/hwtcon/cmd ] || return 1
  printf 'reload %s\n' "$1" > /proc/hwtcon/cmd 2>/dev/null || return 1
  return 0
}

if load_profile "$file"; then
  log "loaded $profile profile ($file)"
  exit 0
fi

log "failed to load $profile profile ($file)"
if [ "$profile" != "stock" ]; then
  stock=/mnt/us/browser112/400_B158_stock.bin.gz
  if load_profile "$stock"; then
    log "loaded stock fallback ($stock)"
    exit 1
  fi
fi
log "stock fallback failed; leaving active waveform unchanged"
exit 2
