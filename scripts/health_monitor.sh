#!/usr/bin/env bash
# System health monitor: checks CPU, memory, disk and process count against thresholds.
# Thresholds can be overridden from the environment, e.g. CPU_THRESHOLD=1 ./health_monitor.sh

CPU_THRESHOLD=${CPU_THRESHOLD:-80}
MEM_THRESHOLD=${MEM_THRESHOLD:-80}
DISK_THRESHOLD=${DISK_THRESHOLD:-80}
PROC_THRESHOLD=${PROC_THRESHOLD:-300}
LOG_FILE=${LOG_FILE:-health_monitor.log}

ts()    { date '+%Y-%m-%d %H:%M:%S'; }
ok()    { echo "$(ts) OK:    $1" | tee -a "$LOG_FILE"; }
alert() { echo "$(ts) ALERT: $1" | tee -a "$LOG_FILE"; ALERTS=$((ALERTS + 1)); }
ALERTS=0

# CPU usage: sample /proc/stat twice, one second apart
read -r _ u1 n1 s1 i1 w1 irq1 sirq1 st1 _ < /proc/stat
sleep 1
read -r _ u2 n2 s2 i2 w2 irq2 sirq2 st2 _ < /proc/stat
total1=$((u1 + n1 + s1 + i1 + w1 + irq1 + sirq1 + st1))
total2=$((u2 + n2 + s2 + i2 + w2 + irq2 + sirq2 + st2))
dtotal=$((total2 - total1))
didle=$(((i2 + w2) - (i1 + w1)))
if [ "$dtotal" -gt 0 ]; then
  CPU=$((100 * (dtotal - didle) / dtotal))
else
  CPU=0
fi

# Memory usage: (total - available) / total
MEM=$(free | awk '/^Mem:/ {printf "%d", ($2 - $7) / $2 * 100}')

# Disk usage of the root filesystem
DISK=$(df / | awk 'NR==2 {gsub("%", "", $5); print $5}')

# Number of running processes
PROCS=$(ps -e --no-headers | wc -l)

[ "$CPU" -gt "$CPU_THRESHOLD" ]   && alert "CPU usage ${CPU}% exceeds ${CPU_THRESHOLD}%"        || ok "CPU usage ${CPU}%"
[ "$MEM" -gt "$MEM_THRESHOLD" ]   && alert "Memory usage ${MEM}% exceeds ${MEM_THRESHOLD}%"    || ok "Memory usage ${MEM}%"
[ "$DISK" -gt "$DISK_THRESHOLD" ] && alert "Disk usage ${DISK}% exceeds ${DISK_THRESHOLD}%"    || ok "Disk usage ${DISK}%"
[ "$PROCS" -gt "$PROC_THRESHOLD" ] && alert "Process count ${PROCS} exceeds ${PROC_THRESHOLD}" || ok "Process count ${PROCS}"

if [ "$ALERTS" -gt 0 ]; then
  echo "$(ts) Top 5 processes by CPU:" | tee -a "$LOG_FILE"
  ps -eo pid,comm,%cpu --sort=-%cpu | head -6 | tee -a "$LOG_FILE"
  exit 1
fi
exit 0