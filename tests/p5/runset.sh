#!/bin/bash
# One P5 run set for one agent: create N sessions, turn 1 (staggered), turn 2 (all at once = burst), turn 3
# (staggered), then object sizes and timing records. usage: runset.sh <label> <agent> <N> [stagger_concurrency]
set -uo pipefail
source "$(git rev-parse --show-toplevel)/tests/settings.env" >/dev/null 2>&1
L=$1; AG=$2; N=$3; C=${4:-20}; D=$(cd "$(dirname "$0")" && pwd); R=$SW_RESULTS; DAY=$(date +%Y%m%d)
SINCE=$(date -u +%Y-%m-%dT%H:%M:%SZ); echo "== $L agent=$AG N=$N start $(date +%H:%M:%S) since=$SINCE"
: > $D/sessions.txt
$D/run.sh $L-create create $AG $N $C | tail -2
python3 -c "import json,sys;[print(r['session']) for r in map(json.loads, open(sys.argv[1])) if r.get('phase')=='create' and r.get('session')]" $R/p5-$L-create-$DAY.jsonl > $D/sessions.txt
echo "  sessions: $(wc -l < $D/sessions.txt)"
$D/run.sh $L-t1 turn 1 $C /driver/turn1.txt | tail -3
$D/run.sh $L-t2burst turn 2 $N /driver/turn2.txt | tail -3
$D/run.sh $L-t3 turn 3 $C /driver/turn3.txt | tail -3
cp $D/sessions.txt $R/p5-sessions-$L-$DAY.txt
$D/sizes.sh $L | tail -7
$D/atelet.sh $L $SINCE
echo "== $L end $(date +%H:%M:%S)"
