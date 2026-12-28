#!/bin/bash
# Fair rerun, Substrate v1.1.0 gVisor. Driver: p2driver (Go, one gRPC connection, in cluster), via tests/p2/run.sh.
# Same index plan and concurrency as sandbox-day.sh. Plus the CPU-limit test (10 agents each at 20m/60m/250m).
# usage: substrate-day.sh templates | prep | tests
set -uo pipefail
D=$(cd "$(dirname "$0")" && pwd); P2=$D/../p2; RUN=$P2/run.sh; source $D/ranges.sh
source "$(git rev-parse --show-toplevel)/tests/settings.env" >/dev/null 2>&1; [ -n "${KUBECONFIG:-}" ] || { echo "set KUBECONFIG in tests/settings.env"; exit 1; }
export PATH="$SW_BIN:$(gcloud info --format='value(installation.sdk_root)')/bin:$PATH"
R=$SW_RESULTS; DAY=$(date +%Y%m%d); STAMP=$R/p3r-substrate-lastsleep-$DAY.txt
CPU=("c20 9100000 9100009" "c60 9100100 9100109" "c250 9100200 9100209")
# Worker layout test: 1000 wake at once, conc 100, from storage, 3 times per layout (1 worker/node, then 3/node).
LAYOUT1=("10000 10999" "11000 11999" "12000 12999"); LAYOUT3=("13000 13999" "14000 14999" "15000 15999")
disk(){ for n in $(kubectl get nodes -l cloud.google.com/gke-nodepool -o name | grep gvisor); do
  kubectl get --raw /api/v1/nodes/${n#node/}/proxy/stats/summary 2>/dev/null | python3 -c 'import json,sys;f=json.load(sys.stdin)["node"]["fs"];print(f"  disk {sys.argv[1]} {f[\"usedBytes\"]/1e9:.1f} GB")' ${n#node/}; done; }
case ${1:-} in
templates)  # after tests/p2/setup.sh (which creates atespace p2 and template p2g)
  ATE=$SW_BIN/kubectl-ate-v1.1.0
  for c in 20 60 250; do $ATE create actor-template -f $D/template-p2g-c$c.yaml 2>&1 | grep -v '^Warning' | tail -1
    for i in $(seq 1 60); do s=$($ATE get actor-template p2g-c$c -a p2 2>&1 | grep -v '^Warning' | tail -1); echo "$s" | grep -qiE "[0-9a-f]{8}-[0-9a-f]{4}-|error" && break; sleep 5; done; echo "template p2g-c$c: $s"; done ;;
prep)
  for b in "${PREP[@]}"; do set -- $b
    # prep = wake, GET once (count=1, untimed, like the agent-sandbox driver's prep), sync suspend (the snapshot)
    $RUN r-create-$1 create $1 $2 100 | tail -1
    $RUN r-prepwake-$1 wake $1 $2 100 | tail -1; python3 $P2/memcheck.py p2 p2g $1 $2 20 1 | tail -1
    $RUN r-prepsleep-$1 suspend $1 $2 100 | tail -1
  done
  for b in "${LAYOUT1[@]}" "${LAYOUT3[@]}"; do set -- $b
    $RUN r-create-$1 create $1 $2 100 | tail -1
    $RUN r-prepwake-$1 wake $1 $2 100 | tail -1; python3 $P2/memcheck.py p2 p2g $1 $2 20 1 | tail -1
    $RUN r-prepsleep-$1 suspend $1 $2 100 | tail -1
  done
  for c in "${CPU[@]}"; do set -- $c
    TPL=p2g-$1 $RUN r-cpu-create-$1 create $2 $3 10 | tail -1; TPL=p2g-$1 $RUN r-cpu-prepwake-$1 wake $2 $3 10 | tail -1
    python3 $P2/memcheck.py p2 p2g-$1 $2 $3 10 1 | tail -1; TPL=p2g-$1 $RUN r-cpu-prepsleep-$1 suspend $2 $3 10 | tail -1
  done
  date +%s > $STAMP; echo "last sleep $(date +%H:%M:%S); tests not before $(date -r $(( $(cat $STAMP)+WAIT_MIN*60 )) +%H:%M:%S)"; disk ;;
tests)
  t=$(( $(cat $STAMP)+WAIT_MIN*60 - $(date +%s) )); [ $t -gt 0 ] && { echo "waiting $t s for the $WAIT_MIN min rule"; sleep $t; }
  echo "== worker disks before the first wake (must be near base)"; disk
  for i in 0 1 2; do n=$((i+1)); echo "== repeat $n $(date +%H:%M:%S)"
    set -- ${SINGLE[$i]}; $RUN r-single-wake-$n wake $1 $2 1 | tail -1; python3 $P2/memcheck.py p2 p2g $1 $2 20 2 | tail -1
    $RUN r-single-sleep-$n suspend $1 $2 20 | tail -1
    set -- ${R200[$i]}; $RUN r-rush200-wake-$n wake $1 $2 100 | tail -1; python3 $P2/memcheck.py p2 p2g $1 $2 20 2 | tail -1
    $RUN r-rush200-sleep-$n suspend $1 $2 100 | tail -1
    set -- ${R500[$i]}; $RUN r-rush500-wake-$n wake $1 $2 100 | tail -1; python3 $P2/memcheck.py p2 p2g $1 $2 20 2 | tail -1
    $RUN r-rush500-sleep-$n suspend $1 $2 100 | tail -1
  done
  set -- $R1000; echo "== rush 1000 $(date +%H:%M:%S)"
  $RUN r-rush1000-wake wake $1 $2 100 | tail -1; python3 $P2/memcheck.py p2 p2g $1 $2 20 2 | tail -1
  $RUN r-rush1000-sleep suspend $1 $2 100 | tail -1
  echo "== CPU limit, one at a time $(date +%H:%M:%S)"
  for c in "${CPU[@]}"; do set -- $c; TPL=p2g-$1 $RUN r-cpu-wake-$1 wake $2 $3 1 | tail -1; python3 $P2/memcheck.py p2 p2g-$1 $2 $3 10 2 | tail -1; done
  echo "== end $(date +%H:%M:%S)" ;;
layout)  # usage: layout 1|3  (run 'layout 1' right after tests, then switch with CLASS=gvisor tests/p2/setup.sh 3 6 16, then 'layout 3')
  L=${2:-}; [ "$L" = 1 ] && G=("${LAYOUT1[@]}") || G=("${LAYOUT3[@]}")
  echo "== workers per node: $L $(date +%H:%M:%S)"; kubectl get pods -n p2w --no-headers 2>/dev/null | awk '{print $3}' | sort | uniq -c
  for i in 0 1 2; do set -- ${G[$i]}; n=$((i+1))
    $RUN r-layout${L}-rush1000-wake-$n wake $1 $2 100 | tail -1
    $RUN r-layout${L}-rush1000-sleep-$n suspend $1 $2 100 | tail -1
  done ;;
*) echo "usage: substrate-day.sh templates | prep | tests | layout 1|3"; exit 1 ;;
esac
