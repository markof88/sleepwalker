#!/bin/bash
# P2 guard for a prep run. usage: guard.sh <label>   (prep label = <label>-prep, run by run.sh)
# Every 30 s: worker node disk (from disklog CSV, nodes > 100 GB only = 200 GB worker disks), Postgres restarts,
# prep failure rate. Stops prep (driver loop + Jobs) on: disk >= 85 %, any Postgres restart, failures > 1 % (after 5000 rows).
# Logs Postgres CPU/memory every 60 s to results/raw/p2-pg-<label>-<date>.csv (time,cpu_m,mem_mi,restarts).
L=$1; R=$SW_RESULTS; DT=$(date +%Y%m%d)
DISK=$R/p2-disk-$L-$DT.csv; PG=$R/p2-pg-$L-$DT.csv; PREP=$R/p2-$L-prep-$DT.csv
source "$(git rev-parse --show-toplevel)/tests/settings.env" >/dev/null 2>&1; [ -n "${KUBECONFIG:-}" ] || { echo "set KUBECONFIG in tests/settings.env"; exit 1; }
export PATH="$(gcloud info --format='value(installation.sdk_root)')/bin:$PATH"
stop() { echo "$(date +%H:%M:%S) GUARD STOP: $1"; pkill -f "run.sh $L-prep"; pkill -f "r1m.sh"; pkill -f "r1m-pace.sh"; pkill -f "p2m/sweep.sh"
  kubectl -n p2 get jobs -o name | grep -- "-$(echo "$L-prep" | tr -c 'a-z0-9\n' '-')" | xargs -r kubectl -n p2 delete --wait=false; exit 1; }
i=0
while sleep 30; do
  i=$((i+1))
  [ $i -gt 6 ] && { [ -f "$DISK" ] && [ $(( $(date +%s) - $(stat -f %m "$DISK") )) -lt 300 ] || stop "disk log missing or stale"; }
  p=$(tail -20 "$DISK" 2>/dev/null | awk -F, '$4>100{print $5}' | sort -n | tail -1)
  [ "${p:-0}" -ge 85 ] && stop "node disk ${p}%"
  rs=$(kubectl -n ate-system get pod postgres-0 -o jsonpath='{.status.containerStatuses[?(@.name=="postgres")].restartCount}' 2>/dev/null)
  [ "${rs:-0}" -gt 0 ] && stop "postgres restarts=$rs"
  if [ -s "$PREP" ]; then n=$(grep -vc '^#' "$PREP"); f=$(awk -F, '!/^#/ && $7!="0"' "$PREP" | wc -l)
    [ "$n" -ge 5000 ] && [ $((f*100)) -gt "$n" ] && stop "prep failures $f of $n"; fi
  if [ $((i%2)) -eq 0 ]; then
    t=$(kubectl top pod postgres-0 -n ate-system --containers --no-headers 2>/dev/null | awk '$2=="postgres"{print $3","$4}' | tr -d 'mMi')
    echo "$(date +%H:%M:%S),${t:-,},${rs:-0}" >> "$PG"
  fi
done
