#!/usr/bin/env bash
set -Eeuo pipefail

fail() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

LOG_FILE=${1:-/var/log/system-health-monitor.log}
CPU_THRESHOLD=${CPU_THRESHOLD:-80}
MEMORY_THRESHOLD=${MEMORY_THRESHOLD:-85}
SWAP_THRESHOLD=${SWAP_THRESHOLD:-50}
DISK_THRESHOLD=${DISK_THRESHOLD:-85}

validate_threshold() {
  local name=$1 value=$2
  if [[ ! $value =~ ^([0-9]|[1-9][0-9]|100)$ ]]; then
    fail "$name must be a whole-number percentage between 0 and 100; received '$value'."
  fi
}

validate_threshold CPU_THRESHOLD "$CPU_THRESHOLD"
validate_threshold MEMORY_THRESHOLD "$MEMORY_THRESHOLD"
validate_threshold SWAP_THRESHOLD "$SWAP_THRESHOLD"
validate_threshold DISK_THRESHOLD "$DISK_THRESHOLD"

for command_name in top free df awk date tee numfmt; do
  command -v "$command_name" >/dev/null 2>&1 || fail "Required command not found: $command_name"
done

umask 027
touch "$LOG_FILE" || fail "Cannot write log file: $LOG_FILE"

log() {
  printf '%s %s\n' "$(date --iso-8601=seconds)" "$*" | tee -a "$LOG_FILE"
}

is_at_or_above() {
  awk -v actual="$1" -v threshold="$2" 'BEGIN { exit !(actual >= threshold) }'
}

cpu_line=$(LC_ALL=C top -bn1 | awk '/Cpu\(s\)/ { print; exit }') || fail 'Could not read CPU metrics from top.'
[[ -n $cpu_line ]] || fail 'Could not parse CPU metrics: top did not report a Cpu(s) line.'
cpu_used=$(awk '
  {
    for (i = 1; i <= NF; i++) {
      if ($i ~ /^id[,]*$/) {
        printf "%.1f", 100 - $(i - 1)
        found = 1
        exit
      }
    }
  }
  END { if (!found) exit 1 }
' <<< "$cpu_line") || fail 'Could not parse CPU idle percentage from top.'

read -r ram_total ram_available < <(free -b | awk '$1 == "Mem:" { print $2, $7 }')
read -r swap_total swap_used < <(free -b | awk '$1 == "Swap:" { print $2, $3 }')
[[ ${ram_total:-} =~ ^[0-9]+$ && $ram_total -gt 0 ]] || fail 'Could not read total RAM from free.'
[[ ${ram_available:-} =~ ^[0-9]+$ ]] || fail 'Could not read available RAM from free.'
[[ ${swap_total:-} =~ ^[0-9]+$ && ${swap_used:-} =~ ^[0-9]+$ ]] || fail 'Could not read swap metrics from free.'

memory_used=$(awk -v total="$ram_total" -v available="$ram_available" 'BEGIN { printf "%.1f", (total - available) * 100 / total }')
if (( swap_total == 0 )); then
  swap_used_pct=0
else
  swap_used_pct=$(awk -v total="$swap_total" -v used="$swap_used" 'BEGIN { printf "%.1f", used * 100 / total }')
fi

disk_used=$(df -P / | awk 'NR == 2 { gsub(/%/, "", $5); print $5 }') || fail 'Could not read root filesystem usage from df.'
[[ $disk_used =~ ^[0-9]+$ ]] || fail 'Could not parse root filesystem usage from df.'

log "INFO CPU usage: ${cpu_used}% (alert threshold: ${CPU_THRESHOLD}%)."
log "INFO RAM usage: ${memory_used}% (available: $(numfmt --to=iec --suffix=B "$ram_available")); alert threshold: ${MEMORY_THRESHOLD}%)."
log "INFO Swap usage: ${swap_used_pct}% (alert threshold: ${SWAP_THRESHOLD}%)."
log "INFO Root filesystem usage: ${disk_used}% (alert threshold: ${DISK_THRESHOLD}%)."

alerts=0
if is_at_or_above "$cpu_used" "$CPU_THRESHOLD"; then
  log "ALERT CPU usage is at or above ${CPU_THRESHOLD}%."
  ((alerts += 1))
fi
if is_at_or_above "$memory_used" "$MEMORY_THRESHOLD"; then
  log "ALERT RAM usage is at or above ${MEMORY_THRESHOLD}%."
  ((alerts += 1))
fi
if is_at_or_above "$swap_used_pct" "$SWAP_THRESHOLD"; then
  log "ALERT swap usage is at or above ${SWAP_THRESHOLD}%."
  ((alerts += 1))
fi
if is_at_or_above "$disk_used" "$DISK_THRESHOLD"; then
  log "ALERT root filesystem usage is at or above ${DISK_THRESHOLD}%."
  ((alerts += 1))
fi
if (( alerts == 0 )); then
  log 'OK All monitored metrics are below their alert thresholds.'
else
  log "SUMMARY ${alerts} resource alert(s) detected."
fi
