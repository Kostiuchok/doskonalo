#!/usr/bin/env bash
# Run before any Docker build. Exits non-zero when building is not safe:
# another build is running, less than 1500 MB RAM available, or disk >= 85%.
set -euo pipefail

min_mem_mb=1500
max_disk_pct=85
fail=0

# Ignore this script's own ancestors (an ssh/bash command line may mention "docker build").
ancestors=" $$ "
pid=$$
while [ "$pid" -gt 1 ]; do
  pid=$(ps -o ppid= -p "$pid" | tr -d ' ')
  [ -n "$pid" ] || break
  ancestors+="$pid "
done

while read -r pid cmd; do
  [ -n "$pid" ] || continue
  case "$ancestors" in *" $pid "*) continue ;; esac
  echo "BLOCKED: build already running: $pid ${cmd:0:120}"
  fail=1
done < <(pgrep -af 'buildkitd|buildkit-runc|docker-buildx|docker (buildx |image )?build|docker compose .*build' || true)

mem=$(free -m | awk '/^Mem:/ {print $7}')
disk=$(df -P / | awk 'NR==2 {sub("%", "", $5); print $5}')
echo "available memory: ${mem} MB (need >= ${min_mem_mb}), disk used: ${disk}% (need < ${max_disk_pct})"
[ "$mem" -ge "$min_mem_mb" ] || { echo "BLOCKED: not enough memory"; fail=1; }
[ "$disk" -lt "$max_disk_pct" ] || { echo "BLOCKED: disk too full"; fail=1; }

exit "$fail"
