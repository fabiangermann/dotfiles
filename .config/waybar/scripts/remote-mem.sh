#!/usr/bin/env bash

REMOTE_HOST="fg@pnwork"

# Fetch CPU (0.5s sample) and RAM in a single SSH connection
STATS=$(ssh -o ConnectTimeout=2 -o BatchMode=yes "$REMOTE_HOST" '
  awk "/^cpu / {print \$2+\$3+\$4+\$6+\$7+\$8, \$2+\$3+\$4+\$5+\$6+\$7+\$8}" /proc/stat
  sleep 0.5
  awk "/^cpu / {print \$2+\$3+\$4+\$6+\$7+\$8, \$2+\$3+\$4+\$5+\$6+\$7+\$8}" /proc/stat
  free -m | awk "/^Mem:/ {print \$3, \$2}"
  df -P -m / | awk "NR==2 {sub(/%/, \"\", \$5); print \$3, \$2, \$5}"
' 2>/dev/null)

if [ -z "$STATS" ]; then
    echo '{"text": "   Offline", "tooltip": "Remote host unreachable", "class": "disconnected"}'
    exit 0
fi

# Parse lines into an array
mapfile -t LINES <<< "$STATS"
read -r ACT1 TOT1 <<< "${LINES[0]}"
read -r ACT2 TOT2 <<< "${LINES[1]}"
read -r USED TOTAL <<< "${LINES[2]}"
# Use% from df, not used/size: df excludes root-reserved blocks, so it reaches 100% when non-root writes start failing.
read -r DISK_USED DISK_TOTAL DISK_PERCENT <<< "${LINES[3]}"

# Calculate CPU %
CPU_DIFF_ACT=$((ACT2 - ACT1))
CPU_DIFF_TOT=$((TOT2 - TOT1))
CPU_PERCENT=$(( CPU_DIFF_TOT > 0 ? (CPU_DIFF_ACT * 100 / CPU_DIFF_TOT) : 0 ))

# Calculate RAM % and GB
RAM_PERCENT=$((USED * 100 / TOTAL))
USED_GB=$(awk "BEGIN {printf \"%.1f\", $USED/1024}")
TOTAL_GB=$(awk "BEGIN {printf \"%.1f\", $TOTAL/1024}")
DISK_USED_GB=$(awk "BEGIN {printf \"%.0f\", $DISK_USED/1024}")
DISK_TOTAL_GB=$(awk "BEGIN {printf \"%.0f\", $DISK_TOTAL/1024}")

# Set CSS class based on whichever metric is higher
MAX_LOAD=$(( CPU_PERCENT > RAM_PERCENT ? CPU_PERCENT : RAM_PERCENT ))
CLASS="normal"
# Disk only escalates to critical: it sits above 65% for long stretches and would pin the warning class.
if [ "$MAX_LOAD" -ge 85 ] || [ "$DISK_PERCENT" -ge 90 ]; then
    CLASS="critical"
elif [ "$MAX_LOAD" -ge 65 ]; then
    CLASS="warning"
fi

echo "{\"text\": \" ${CPU_PERCENT}%   ${RAM_PERCENT}%  󰋊 ${DISK_PERCENT}%\", \"tooltip\": \"Remote CPU: ${CPU_PERCENT}%\nRemote RAM: ${USED_GB}GB / ${TOTAL_GB}GB (${RAM_PERCENT}%)\nRemote Disk (/): ${DISK_USED_GB}GB / ${DISK_TOTAL_GB}GB (${DISK_PERCENT}%)\", \"class\": \"$CLASS\"}"

