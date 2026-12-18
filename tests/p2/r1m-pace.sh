#!/bin/bash
# P2 1M prep with disk pacing (17.12.2026). Prep speed is ~43/s at conc 200 and 500 alike, which would hold worker
# disks at ~83 % (30 min detach delay x 12 MB local snapshot). So: 10k chunks, each starts only when every worker disk
# (nodes > 100 GB) is below LIMIT (70 %). Chunk CSVs are appended to p2-r1m-prep-<date>.csv (guard reads it).
# Then state, 36 min detach wait, tests.sh r1m 500000 (same as r1m.sh). usage: r1m-pace.sh <first> [last] [conc]
set -uo pipefail
source "$(git rev-parse --show-toplevel)/tests/settings.env" >/dev/null 2>&1; [ -n "${KUBECONFIG:-}" ] || { echo "set KUBECONFIG in tests/settings.env"; exit 1; }
export PATH="$SW_BIN:$(gcloud info --format='value(installation.sdk_root)')/bin:$PATH"
D=$(cd "$(dirname "$0")" && pwd); RAW=$SW_RESULTS; DT=$(date +%Y%m%d)
F=$1; LA=${2:-999999}; C=${3:-200}; STEP=10000; LIMIT=${LIMIT:-70}
DISK=$RAW/p2-disk-r1m-$DT.csv; ALL=$RAW/p2-r1m-prep-$DT.csv
maxdisk() { tail -14 "$DISK" | awk -F, '$4>100{last[$2]=$5} END{m=0; for(k in last) if(last[k]>m) m=last[k]; print m}'; }
echo "### r1m paced prep $F-$LA conc=$C limit=$LIMIT% start $(date +%H:%M:%S)"
for ((s=F; s<=LA; s+=STEP)); do
  e=$(( s+STEP-1 < LA ? s+STEP-1 : LA )); w=0
  while [ "$(maxdisk)" -ge "$LIMIT" ]; do sleep 30; w=$((w+30)); done
  $D/run.sh r1m-prep-$s prep $s $e $C 120s | tail -1 || { echo "### ABORT chunk $s (run.sh failed) $(date +%H:%M:%S)"; exit 1; }
  grep -v '^#' $RAW/p2-r1m-prep-$s-$DT.csv >> "$ALL"
  echo "  chunk $s-$e done $(date +%H:%M:%S) waited ${w}s disk_max=$(maxdisk)% total_prep=$(grep -c . "$ALL")"
done
echo "### r1m prep done $(date +%H:%M:%S)"
$D/state.sh r1m-after-prep
echo "### detach wait 2160 s from $(date +%H:%M:%S)"; sleep 2160
$D/tests.sh r1m 500000
echo "### r1m done $(date +%H:%M:%S)"
