#!/bin/bash
# Snapshot size per template (18.12 memory sweep): 10 random actors of each template, bytes + objects in GCS.
# usage: size.sh <label> [templates...]   -> results/raw/p2-size-<label>-<date>.txt
set -uo pipefail
L=$1; shift; TPLS=${*:-p2g p2m50 p2m200 p2m500}; OUT=$SW_RESULTS/p2-size-$L-$(date +%Y%m%d).txt
source "$(git rev-parse --show-toplevel)/tests/settings.env" >/dev/null 2>&1; [ -n "${KUBECONFIG:-}" ] || { echo "set KUBECONFIG in tests/settings.env"; exit 1; }
export PATH="$SW_BIN:$(gcloud info --format='value(installation.sdk_root)')/bin:$PATH"
{
echo "== $L $(date +%H:%M:%S)"
for T in $TPLS; do
  UIDS=$(kubectl -n ate-system exec postgres-0 -c postgres -- psql -U postgres -d atepg -Atc "SET search_path=substrate; SELECT uid FROM actors WHERE name LIKE '$T-%' ORDER BY random() LIMIT 10" 2>/dev/null | grep -E '^[0-9a-f-]{36}$')
  tb=0; to=0; n=0; mn=0; mx=0
  for u in $UIDS; do l=$(gcloud storage ls -l -r "gs://${SW_SNAP_BUCKET}/snapshots/atespaces/p2/actors/$u/" 2>/dev/null | grep -E '^ *[0-9]+ ')
    b=$(echo "$l" | awk '{s+=$1} END{print s+0}'); o=$(echo "$l" | grep -c .); tb=$((tb+b)); to=$((to+o)); n=$((n+1))
    [ $mn = 0 ] || [ $b -lt $mn ] && mn=$b; [ $b -gt $mx ] && mx=$b; done
  [ $n -gt 0 ] && echo "$T n=$n mean_mb=$(echo "scale=1; $tb/$n/1000000" | bc) min_mb=$(echo "scale=1; $mn/1000000" | bc) max_mb=$(echo "scale=1; $mx/1000000" | bc) objects/actor=$(echo "scale=1; $to/$n" | bc)"
done
} | tee "$OUT"
