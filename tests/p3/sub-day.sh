#!/bin/bash
# P3 Substrate gVisor test day: same steps and client concurrency (100) as day.sh (agent-sandbox).
# Driver: tests/p4/driver.py (kubectl-ate in the cluster). Actors p3g-00000..00999 from template p3g.
# Prep = wake all, GET once (count=1, untimed), sync suspend (= the snapshot). Every timed wake is followed by an
# untimed memory check (memcheck.py: GET via kubectl ate proxy, count>=2 = memory kept).
set -uo pipefail
D=$(cd "$(dirname "$0")" && pwd); P4=$D/../p4
source "$(git rev-parse --show-toplevel)/tests/settings.env" >/dev/null 2>&1; export PATH="$SW_BIN:$(gcloud info --format='value(installation.sdk_root)')/bin:$PATH"
R=$SW_RESULTS; DAY=$(date +%Y%m%d)
mem(){ python3 $D/memcheck.py p4 p3g 0 $1 25 ${3:-2} > $R/p3g-mem-$2-$DAY.csv 2>$R/p3g-mem-$2-$DAY.err; echo "  memory $2: $(tail -1 $R/p3g-mem-$2-$DAY.err)"; }
state(){ kubectl ate get actors -a p4 2>/dev/null | grep -v Warning | awk 'NR>1{print $4}' | sort | uniq -c | awk '{print "  actors",$0}'
  kubectl top nodes --no-headers 2>/dev/null | grep -- -gvisor- | awk '{print "  node",$1,$2,$3,$4,$5}'
  kubectl ate get workers 2>/dev/null | grep -v Warning | awk 'NR>1{print "  worker",$0}'; }
echo "== start $(date +%H:%M:%S)"
$P4/run.sh p3g-create1000 create p4 p3g 0 999 100 | tail -2
$P4/run.sh p3g-prepwake1000 wake p4 p3g 0 999 100 | tail -2
mem 999 prep 1
$P4/run.sh p3g-prepsleep1000 suspend p4 p3g 0 999 100 | tail -2
state
$P4/run.sh p3g-single-wake wake p4 p3g 0 19 1 | tail -2; mem 19 single
$P4/run.sh p3g-single-sleep suspend p4 p3g 0 19 20 | tail -2
for N in 200 500 1000; do
  echo "== rush $N $(date +%H:%M:%S)"
  $P4/run.sh p3g-rush$N-wake wake p4 p3g 0 $((N-1)) 100 | tail -3
  state; mem $((N-1)) rush$N
  $P4/run.sh p3g-rush$N-sleep suspend p4 p3g 0 $((N-1)) 100 | tail -2
done
echo "== end $(date +%H:%M:%S)"
