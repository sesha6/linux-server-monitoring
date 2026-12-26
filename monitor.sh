#!/usr/bin/env bash
# Lightweight Linux host monitor. Safe for a lab VM; review before production use.
set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
LOG_FILE="${LOG_FILE:-$SCRIPT_DIR/logs/monitor.csv}"
CPU_THRESHOLD="${CPU_THRESHOLD:-80}"
MEMORY_THRESHOLD="${MEMORY_THRESHOLD:-85}"
DISK_THRESHOLD="${DISK_THRESHOLD:-85}"
ROOT_FS="${ROOT_FS:-/}"
INTERVAL=60
ONCE=false
SERVICES=()
PROCESSES=()

usage() {
  cat <<'USAGE'
Usage: ./monitor.sh [options]

Options:
  --once                 Collect one sample and exit.
  --interval SECONDS     Repeat interval in seconds (minimum 5; default 60).
  --log-file PATH        CSV output path.
  --cpu-threshold N      CPU warning percentage (default 80).
  --memory-threshold N   Memory warning percentage (default 85).
  --disk-threshold N     Disk warning percentage (default 85).
  --root-fs PATH         Filesystem path to inspect (default /).
  --service NAME         Check a systemd service; may be repeated.
  --process NAME         Check that a process name is running; may be repeated.
  -h, --help             Show this help.

Environment variables with the same names (without --) can set defaults.
USAGE
}

is_number() { [[ "${1:-}" =~ ^[0-9]+([.][0-9]+)?$ ]]; }

while (($#)); do
  case "$1" in
    --once) ONCE=true; shift ;;
    --interval) INTERVAL="${2:?Missing value for --interval}"; shift 2 ;;
    --log-file) LOG_FILE="${2:?Missing value for --log-file}"; shift 2 ;;
    --cpu-threshold) CPU_THRESHOLD="${2:?Missing value for --cpu-threshold}"; shift 2 ;;
    --memory-threshold) MEMORY_THRESHOLD="${2:?Missing value for --memory-threshold}"; shift 2 ;;
    --disk-threshold) DISK_THRESHOLD="${2:?Missing value for --disk-threshold}"; shift 2 ;;
    --root-fs) ROOT_FS="${2:?Missing value for --root-fs}"; shift 2 ;;
    --service) SERVICES+=("${2:?Missing service name}"); shift 2 ;;
    --process) PROCESSES+=("${2:?Missing process name}"); shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

if ! [[ "$INTERVAL" =~ ^[0-9]+$ ]] || ((INTERVAL < 5)); then
  echo "Interval must be an integer of at least 5 seconds." >&2
  exit 2
fi
for threshold in "$CPU_THRESHOLD" "$MEMORY_THRESHOLD" "$DISK_THRESHOLD"; do
  if ! is_number "$threshold" || ! awk -v n="$threshold" 'BEGIN {exit !(n >= 0 && n <= 100)}'; then
    echo "Thresholds must be numbers between 0 and 100." >&2
    exit 2
  fi
done

for command_name in awk df date ps head; do
  command -v "$command_name" >/dev/null 2>&1 || {
    echo "Required command not found: $command_name" >&2
    exit 1
  }
done

cpu_usage() {
  local user1 nice1 system1 idle1 iowait1 irq1 softirq1 steal1 total1
  local user2 nice2 system2 idle2 iowait2 irq2 softirq2 steal2 total2
  read -r _ user1 nice1 system1 idle1 iowait1 irq1 softirq1 steal1 _ < /proc/stat
  total1=$((user1 + nice1 + system1 + idle1 + iowait1 + irq1 + softirq1 + steal1))
  sleep 1
  read -r _ user2 nice2 system2 idle2 iowait2 irq2 softirq2 steal2 _ < /proc/stat
  total2=$((user2 + nice2 + system2 + idle2 + iowait2 + irq2 + softirq2 + steal2))
  local idle_delta=$(((idle2 + iowait2) - (idle1 + iowait1)))
  local total_delta=$((total2 - total1))
  if ((total_delta <= 0)); then
    printf '0.0'
  else
    awk -v idle="$idle_delta" -v total="$total_delta" 'BEGIN {printf "%.1f", (1 - idle/total) * 100}'
  fi
}

memory_usage() {
  awk '
    /MemTotal:/ {total=$2}
    /MemAvailable:/ {available=$2}
    END {
      if (total <= 0) {print "0.0"; exit}
      printf "%.1f", (total-available)*100/total
    }
  ' /proc/meminfo
}

disk_usage() {
  df -P "$ROOT_FS" | awk 'NR == 2 {gsub(/%/, "", $5); print $5}'
}

check_processes() {
  local process status
  for process in "${PROCESSES[@]}"; do
    if ! command -v pgrep >/dev/null 2>&1; then
      status="pgrep-unavailable"
    elif pgrep -x "$process" >/dev/null 2>&1; then
      status="running"
    else
      status="not-running"
    fi
    printf 'PROCESS %-24s %s\n' "$process" "$status"
    if [[ "$status" != "running" ]]; then
      ALERTS+=("process:$process:$status")
    fi
  done
}

check_services() {
  local service status
  for service in "${SERVICES[@]}"; do
    if ! command -v systemctl >/dev/null 2>&1; then
      status="systemctl-unavailable"
    elif systemctl is-active --quiet "$service"; then
      status="active"
    else
      status="inactive"
    fi
    printf 'SERVICE %-24s %s\n' "$service" "$status"
    if [[ "$status" != "active" ]]; then
      ALERTS+=("service:$service:$status")
    fi
  done
}

collect_once() {
  local timestamp cpu memory disk status
  local -a ALERTS=()
  timestamp="$(date -Is)"
  cpu="$(cpu_usage)"
  memory="$(memory_usage)"
  disk="$(disk_usage)"

  printf '\nTimestamp: %s\n' "$timestamp"
  printf '%-18s %8s\n' "CPU usage" "${cpu}%"
  printf '%-18s %8s\n' "Memory usage" "${memory}%"
  printf '%-18s %8s\n' "Disk usage ($ROOT_FS)" "${disk}%"
  printf '%-18s %s\n' "Load average" "$(awk '{print $1 " / " $2 " / " $3}' /proc/loadavg)"
  printf '%-18s %s\n' "Uptime" "$(uptime -p 2>/dev/null || awk '{print int($1/86400) " days"}' /proc/uptime)"
  printf '\nTop processes by CPU:\n'
  ps -eo pid,comm,%cpu,%mem --sort=-%cpu | head -n 6

  check_services
  check_processes

  if awk -v x="$cpu" -v limit="$CPU_THRESHOLD" 'BEGIN {exit !(x >= limit)}'; then ALERTS+=("cpu:${cpu}%"); fi
  if awk -v x="$memory" -v limit="$MEMORY_THRESHOLD" 'BEGIN {exit !(x >= limit)}'; then ALERTS+=("memory:${memory}%"); fi
  if awk -v x="$disk" -v limit="$DISK_THRESHOLD" 'BEGIN {exit !(x >= limit)}'; then ALERTS+=("disk:${disk}%"); fi

  if ((${#ALERTS[@]})); then
    status="WARNING"
    printf 'STATUS: WARNING\n'
    printf 'ALERT: %s\n' "${ALERTS[@]}"
  else
    status="OK"
    printf 'STATUS: OK\n'
  fi

  mkdir -p "$(dirname -- "$LOG_FILE")"
  if [[ ! -f "$LOG_FILE" ]]; then
    printf 'timestamp,cpu_percent,memory_percent,disk_percent,root_fs,status\n' > "$LOG_FILE"
  fi
  printf '%s,%s,%s,%s,%s,%s\n' \
    "$timestamp" "$cpu" "$memory" "$disk" "$ROOT_FS" "$status" >> "$LOG_FILE"
}

if [[ "$ONCE" == true ]]; then
  collect_once
else
  echo "Monitoring started. Interval: ${INTERVAL}s. Log: $LOG_FILE (Ctrl+C to stop)."
  while true; do
    collect_once
    sleep "$INTERVAL"
  done
fi
