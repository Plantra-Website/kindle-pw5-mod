#!/bin/sh
# battery-log.sh - small battery/thermal/CPU logger for Kindle PW5.
# Writes CSV rows to /mnt/us/battery-log.csv (override with BATTERY_LOG).
# Usage: battery-log.sh [once|daemon|show]
#   once     append one sample (default)
#   daemon   append a sample every BATTERY_LOG_INTERVAL seconds (default 300)
#   show     print the current CSV log

LOG="${BATTERY_LOG:-/mnt/us/battery-log.csv}"
INTERVAL="${BATTERY_LOG_INTERVAL:-300}"
PIDFILE=/var/tmp/battery-log.pid
HEADER="timestamp,epoch,uptime_s,suspend_s,batt_pct,batt_status,batt_mv,batt_ma,batt_temp_c,batt_charge_uah,batt_full_uah,batt_cycle,cpu_temp_c,ap_temp_c,pcb_temp_c,apc_temp_c,hwtcon_temp_c,hwtcon_zone,gov_cpu0,gov_cpu1,freq_cpu0_khz,freq_cpu1_khz,load1,load5,load15,mem_avail_kb,swap_used_kb"

ensure_header() {
  if [ ! -s "$LOG" ]; then
    echo "$HEADER" >> "$LOG" 2>/dev/null
  fi
}

read_mv() {
  v=$(cat "$1" 2>/dev/null)
  awk -v v="${v:-0}" 'BEGIN { printf "%.0f", v / 1000 }'
}

read_temp_c() {
  v=$(cat "$1" 2>/dev/null)
  awk -v v="${v:-0}" 'BEGIN { printf "%.1f", v / 1000 }'
}

sample() {
  ts=$(date '+%Y-%m-%d %H:%M:%S')
  epoch=$(date +%s)
  read uptime _ < /proc/uptime
  btime=$(awk '/^btime / {print $2}' /proc/stat 2>/dev/null)
  suspend_s=$(awk -v e="$epoch" -v b="${btime:-0}" -v u="${uptime:-0}" 'BEGIN { d = e - b - int(u); if (d < 0) d = 0; print d }')

  bat=/sys/class/power_supply/bd71827_bat
  pct=$(cat "$bat/capacity" 2>/dev/null)
  status=$(cat "$bat/status" 2>/dev/null)
  mv=$(read_mv "$bat/voltage_now")
  i_raw=$(cat "$bat/current_now" 2>/dev/null)
  ma=$(awk -v i="${i_raw:-0}" 'BEGIN { printf "%.0f", i / 1000 }')
  btemp=$(cat "$bat/temp" 2>/dev/null)
  charge=$(cat "$bat/charge_now" 2>/dev/null)
  full=$(cat "$bat/charge_full" 2>/dev/null)
  cycle=$(cat "$bat/battery_cycle" 2>/dev/null)

  cpu_temp=$(read_temp_c /sys/class/thermal/thermal_zone0/temp)
  ap_temp=""
  pcb_temp=""
  apc_temp=""
  for z in /sys/class/thermal/thermal_zone*; do
    [ -d "$z" ] || continue
    ztype=$(cat "$z/type" 2>/dev/null)
    ztemp=$(cat "$z/temp" 2>/dev/null)
    [ -n "$ztemp" ] || continue
    case "$ztype" in
      mtktsAP) ap_temp=$(awk -v x="$ztemp" 'BEGIN { printf "%.1f", x / 1000 }') ;;
      mtktspcb1) pcb_temp=$(awk -v x="$ztemp" 'BEGIN { printf "%.1f", x / 1000 }') ;;
      mtktspcb3) apc_temp=$(awk -v x="$ztemp" 'BEGIN { printf "%.1f", x / 1000 }') ;;
    esac
  done

  hw=$(cat /proc/hwtcon/temp 2>/dev/null)
  htemp=$(printf '%s' "$hw" | sed -n 's/.*temp:\([^ ]*\).*/\1/p')
  hzone=$(printf '%s' "$hw" | sed -n 's/.*temp_zone:\([^ ]*\).*/\1/p')

  gov0=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2>/dev/null)
  gov1=$(cat /sys/devices/system/cpu/cpu1/cpufreq/scaling_governor 2>/dev/null)
  freq0=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq 2>/dev/null)
  freq1=$(cat /sys/devices/system/cpu/cpu1/cpufreq/scaling_cur_freq 2>/dev/null)
  read l1 l5 l15 _ < /proc/loadavg

  memavail=$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo 2>/dev/null)
  swaptotal=$(awk '/^SwapTotal:/ {print $2}' /proc/meminfo 2>/dev/null)
  swapfree=$(awk '/^SwapFree:/ {print $2}' /proc/meminfo 2>/dev/null)
  swapused=$(( ${swaptotal:-0} - ${swapfree:-0} ))

  echo "$ts,$epoch,$uptime,$suspend_s,${pct:-},${status:-},$mv,$ma,${btemp:-},${charge:-},${full:-},${cycle:-},$cpu_temp,${ap_temp:-},${pcb_temp:-},${apc_temp:-},${htemp:-},${hzone:-},${gov0:-},${gov1:-},${freq0:-},${freq1:-},${l1:-},${l5:-},${l15:-},${memavail:-},$swapused" >> "$LOG" 2>/dev/null
}

daemon() {
  if [ -f "$PIDFILE" ]; then
    old=$(cat "$PIDFILE" 2>/dev/null)
    if [ -n "$old" ] && kill -0 "$old" 2>/dev/null; then
      exit 0
    fi
  fi
  echo $$ > "$PIDFILE" 2>/dev/null
  ensure_header
  while true; do
    sample
    sleep "$INTERVAL"
  done
}

case "${1:-once}" in
  once|sample)
    ensure_header
    sample
    ;;
  daemon)
    daemon
    ;;
  show|cat)
    cat "$LOG" 2>/dev/null
    ;;
  *)
    echo "usage: $0 [once|daemon|show]" >&2
    exit 2
    ;;
esac
