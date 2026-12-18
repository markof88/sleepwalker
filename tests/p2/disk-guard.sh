#!/bin/bash
# Stops P2 prep if any worker node passes the limit (default 85 %). Reads the disklog CSV.
F=$1; LIM=${2:-85}
while sleep 30; do
  p=$(tail -7 "$F" | awk -F, '$2!="71x8"{print $5}' | sort -n | tail -1)
  if [ "${p:-0}" -ge "$LIM" ]; then echo "$(date +%H:%M:%S) GUARD: node disk ${p}% >= $LIM%, stopping prep"; pkill -f "run.sh r100k2-prep"; source "$(git rev-parse --show-toplevel)/tests/settings.env" >/dev/null 2>&1; kubectl -n p2 get jobs -o name | grep r100k2-prep | xargs -r kubectl -n p2 delete --wait=false; exit 1; fi
done
