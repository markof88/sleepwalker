#!/bin/bash
# Fair rerun, agent-sandbox v1.0.15 + GKE Pod snapshots. Driver: tests/p3/driver.py (direct API, in cluster).
# usage: sandbox-day.sh prep | tests
set -uo pipefail
D=$(cd "$(dirname "$0")" && pwd); P3=$D/../p3; source $D/ranges.sh
source "$(git rev-parse --show-toplevel)/tests/settings.env" >/dev/null 2>&1; [ -n "${KUBECONFIG:-}" ] || { echo "set KUBECONFIG in tests/settings.env"; exit 1; }
export PATH="$SW_BIN:$(gcloud info --format='value(installation.sdk_root)')/bin:$PATH"
R=$SW_RESULTS; DAY=$(date +%Y%m%d); STAMP=$R/p3r-sandbox-lastsleep-$DAY.txt
mem(){ python3 - "$1" <<'PY'
import sys,re
rows=[l.rstrip("\n").split(",",8) for l in open(sys.argv[1]) if not l.startswith("#") and l.count(",")>=8]
r=sum("restored=True" in x[8] for x in rows); c=[re.search(r"count=(\d+)",x[8]) for x in rows]
print(f"  memory: restored=True {r}/{len(rows)}, count>=2 {sum(1 for m in c if m and int(m.group(1))>=2)}/{len(rows)}")
PY
}
case ${1:-} in
prep)
  for b in "${PREP[@]}"; do set -- $b
    $P3/run.sh r-create-$1 create p3 c $1 $2 100 900 | tail -1
    $P3/run.sh r-prep-$1 prep p3 c $1 $2 100 900 | tail -1
  done
  date +%s > $STAMP; echo "last sleep $(date +%H:%M:%S); tests not before $(date -r $(( $(cat $STAMP)+WAIT_MIN*60 )) +%H:%M:%S)" ;;
tests)
  t=$(( $(cat $STAMP)+WAIT_MIN*60 - $(date +%s) )); [ $t -gt 0 ] && { echo "waiting $t s for the $WAIT_MIN min rule"; sleep $t; }
  for i in 0 1 2; do n=$((i+1)); echo "== repeat $n $(date +%H:%M:%S)"
    set -- ${SINGLE[$i]}; $P3/run.sh r-single-wake-$n wake p3 c $1 $2 1 600 | tail -1; mem $R/p3-r-single-wake-$n-$DAY.csv
    $P3/run.sh r-single-sleep-$n sleep p3 c $1 $2 20 600 | tail -1
    set -- ${R200[$i]}; $P3/run.sh r-rush200-wake-$n wake p3 c $1 $2 100 900 | tail -1; mem $R/p3-r-rush200-wake-$n-$DAY.csv
    $P3/run.sh r-rush200-sleep-$n sleep p3 c $1 $2 100 900 | tail -1
    set -- ${R500[$i]}; $P3/run.sh r-rush500-wake-$n wake p3 c $1 $2 100 900 | tail -1; mem $R/p3-r-rush500-wake-$n-$DAY.csv
    $P3/run.sh r-rush500-sleep-$n sleep p3 c $1 $2 100 900 | tail -1
  done
  set -- $R1000; echo "== rush 1000 $(date +%H:%M:%S)"
  $P3/run.sh r-rush1000-wake wake p3 c $1 $2 100 900 | tail -1; mem $R/p3-r-rush1000-wake-$DAY.csv
  $P3/run.sh r-rush1000-sleep sleep p3 c $1 $2 100 900 | tail -1
  echo "== end $(date +%H:%M:%S)" ;;
*) echo "usage: sandbox-day.sh prep | tests"; exit 1 ;;
esac
