#!/bin/bash
# Clean kagent burst rerun (stock kagent v1.0.2): one set of N sessions, turn 1 staggered, then 6 bursts of the SAME
# prompt (turn2.txt) at once, alternating kagent-postgresql CPU limit 0.5 / 2 (3 each, interleaved so the growing
# history hits both equally). Controller restarted before every burst. Pause between bursts so all sessions sleep.
# usage: burst-rerun.sh <N> [pause_s]
set -uo pipefail
source "$(git rev-parse --show-toplevel)/tests/settings.env" >/dev/null 2>&1; export PATH="$SW_BIN:$(gcloud info --format='value(installation.sdk_root)')/bin:$PATH"
N=$1; PAUSE=${2:-180}; D=$(cd "$(dirname "$0")" && pwd); R=$SW_RESULTS; DAY=$(date +%Y%m%d); L=rr
PG=$(kubectl -n kagent get deploy,statefulset -o name | grep -i postgres | head -1); [ -n "$PG" ] || { echo "no postgres workload"; exit 1; }
echo "== start $(date +%H:%M:%S) postgres=$PG N=$N"
: > $D/sessions.txt
$D/run.sh $L-create create coder $N 20 | tail -2
python3 -c "import json,sys;[print(r['session']) for r in map(json.loads, open(sys.argv[1])) if r.get('phase')=='create' and r.get('session')]" $R/p5-$L-create-$DAY.jsonl > $D/sessions.txt
echo "  sessions: $(wc -l < $D/sessions.txt)"; cp $D/sessions.txt $R/p5-sessions-$L-$DAY.txt
$D/run.sh $L-t1 turn 1 20 /driver/turn1.txt | tail -3
t=2
for cpu in 500m 2 500m 2 500m 2; do
  sleep $PAUSE
  kubectl -n kagent set resources $PG --limits=cpu=$cpu >/dev/null; kubectl -n kagent rollout status $PG --timeout=600s | tail -1
  kubectl -n kagent rollout restart deploy/kagent-controller >/dev/null; kubectl -n kagent rollout status deploy/kagent-controller --timeout=600s | tail -1
  echo "== burst $t pg_cpu=$(kubectl -n kagent get $PG -o jsonpath='{.spec.template.spec.containers[0].resources.limits.cpu}') $(date +%H:%M:%S)"
  $D/run.sh $L-burst$t-pg$cpu turn $t $N /driver/turn2.txt | tail -3
  t=$((t+1))
done
kubectl -n kagent set resources $PG --limits=cpu=500m >/dev/null
echo "== end $(date +%H:%M:%S)"
