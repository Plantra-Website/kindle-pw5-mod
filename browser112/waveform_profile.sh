#!/bin/sh
# Load a scoped PW5 waveform profile through the hwtcon runtime reload path.
# Usage: waveform_profile.sh browser|koreader|stock
# Falls back to the unmodified stock profile on a missing file or reload error.
# Logs decisions to /mnt/us/koreader-boot.log (timestamped like the boot hook).

LOG=/mnt/us/koreader-boot.log
log() { echo "$(date '+%Y-%m-%d %H:%M:%S') waveform: $*" >> "$LOG" 2>/dev/null; }

profile="$1"
case "$profile" in
  browser|koreader|stock) ;;
  *) log "invalid profile '$profile'"; exit 2 ;;
esac

load_path() {
  [ -f "$1" ] || return 1
  [ -w /proc/hwtcon/cmd ] || return 1
  printf 'reload %s\n' "$1" > /proc/hwtcon/cmd 2>/dev/null || return 1
  return 0
}

load_variant() {
  variant_name=$1
  # Prefer the raw .wbf cache on /var/local (ext3): hwtcon reload is ~0.08 s
  # cold instead of 1.5-2.5 s for a raw/gzip file on FUSE /mnt/us. Fall back to
  # /mnt/us .wbf then .bin.gz so the profiles still work without the cache.
  for file in \
      "/var/local/waveform-profiles/400_B158_${variant_name}.wbf" \
      "/mnt/us/browser112/400_B158_${variant_name}.wbf" \
      "/mnt/us/browser112/400_B158_${variant_name}.bin.gz"; do
    [ -f "$file" ] || continue
    if load_path "$file"; then
      log "loaded $variant_name profile ($file)"
      return 0
    fi
    log "failed to load $variant_name profile ($file)"
  done
  return 1
}

if load_variant "$profile"; then
  exit 0
fi

if [ "$profile" != "stock" ]; then
  if load_variant stock; then
    log "loaded stock fallback"
    exit 1
  fi
fi
log "stock fallback failed; leaving active waveform unchanged"
exit 2
