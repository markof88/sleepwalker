#!/bin/bash
# P3 agent-sandbox test day, same steps and client concurrency (100) as P4: create + sleep 1000, single wake x20,
# rush 200/500/1000 (sleep all between). Every wake row carries restored= and reply=count (memory check).
set -uo pipefail
D=$(cd "$(dirname "$0")" && pwd)
source "$(git rev-parse --show-toplevel)/tests/settings.env" >/dev/null 2>&1; export PATH="$SW_BIN:$(gcloud info --format='value(installation.sdk_root)')/bin:$PATH"
P=agents-sandbox-gvisor-n4hm
mem(){ python3 - "$1" <<'PY'
import sys,re
rows=[l.rstrip("\n").split(",",8) for l in open(sys.argv[1]) if not l.startswith("#") and l.count(",")>=8]
r=sum("restored=True" in x[8] for x in rows); c=[re.search(r"count=(\d+)",x[8]) for x in rows]
print(f"  memory: restored=True {r}/{len(rows)}, replies with count>=2 {sum(1 for m in c if m and int(m.group(1))>=2)}/{len(rows)}")
PY
}
R=$SW_RESULTS; DAY=$(date +%Y%m%d)
echo "== start $(date +%H:%M:%S)"
$D/run.sh create1000 create p3 c 0 999 100 900 | tail -2
$D/run.sh prep1000 prep p3 c 0 999 100 900 | tail -2
kubectl -n p3 get pods --no-headers 2>/dev/null | wc -l | sed 's/^/  pods left after prep: /'
$D/run.sh single-wake wake p3 c 0 19 1 600 | tail -2; mem $R/p3-single-wake-$DAY.csv
$D/run.sh single-sleep sleep p3 c 0 19 20 600 | tail -2
for N in 200 500 1000; do
  echo "== rush $N $(date +%H:%M:%S)"
  $D/run.sh rush$N-wake wake p3 c 0 $((N-1)) 100 900 | tail -3; mem $R/p3-rush$N-wake-$DAY.csv
  kubectl top nodes -l cloud.google.com/gke-nodepool=$P --no-headers 2>/dev/null | awk '{print "  node",$1,$2,$3,$4,$5}'
  kubectl -n p3 get pods -o wide --no-headers 2>/dev/null | awk '{print $7}' | sort | uniq -c | awk '{print "  pods/node",$0}'
  $D/run.sh rush$N-sleep sleep p3 c 0 $((N-1)) 100 900 | tail -2
done
echo "== end $(date +%H:%M:%S)"
