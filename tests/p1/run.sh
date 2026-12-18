#!/bin/bash
# P1: wake an actor on another node. Usage: run.sh <pool n4|c4> <runs>
# Per run: create, resume (cold, from template snapshot), count=1, sync suspend, cordon the node and delete
# the workers there, resume on the other node (restore from GCS), count must be 2 with the same boot_id.
set -uo pipefail
POOL=$1; RUNS=$2
source "$(git rev-parse --show-toplevel)/tests/settings.env" >/dev/null 2>&1
export PATH="$SW_BIN:$(gcloud info --format='value(installation.sdk_root)')/bin:$PATH"
A="-a ate-p1"; NS=ate-p1
now(){ python3 -c 'import time;print(f"{time.time():.3f}")'; }
q(){ grep -v "^Warning: no --token-file"; }
wpod(){ kubectl ate get actor "$1" $A 2>/dev/null | q | awk 'NR==2{print $5}' | cut -d/ -f2; }
call(){ kubectl ate proxy actor "$1" 18181:80 $A >/dev/null 2>&1 & local P=$!; for i in $(seq 1 30); do r=$(curl -s -m 5 localhost:18181/$2) && [ -n "$r" ] && break; sleep 0.5; done; kill $P; wait $P 2>/dev/null; echo "$r"; }
for i in $(seq 1 "$RUNS"); do
  act="p1-$POOL-$(date +%H%M%S)-$i"
  kubectl ate create actor "$act" $A --template "p1-$POOL" 2>&1 | q >/dev/null
  t0=$(now); kubectl ate resume actor "$act" $A 2>&1 | q >/dev/null; t1=$(now)
  w1=$(wpod "$act"); n1=$(kubectl -n $NS get pod "$w1" -o jsonpath='{.spec.nodeName}')
  r1=$(call "$act" a)
  t2=$(now); kubectl ate suspend actor "$act" $A --mode=sync 2>&1 | q >/dev/null; t3=$(now)
  [ -z "$n1" ] && { echo "run=$act ERROR no node for worker $w1"; continue; }
  kubectl cordon "$n1" >/dev/null
  kubectl -n $NS delete pod -l ate.dev/worker-pool=p1-$POOL --field-selector spec.nodeName="$n1" --wait=true >/dev/null 2>&1
  for k in $(seq 1 150); do ok=$(kubectl -n $NS get pods -l ate.dev/worker-pool=p1-$POOL -o jsonpath='{range .items[*]}{.status.phase}{" "}{.spec.nodeName}{"\n"}{end}' | grep -c "^Running "); [ "$ok" -ge 2 ] && break; sleep 2; done
  t4=$(now); kubectl ate resume actor "$act" $A 2>&1 | q >/dev/null; t5=$(now)
  w2=$(wpod "$act"); n2=$(kubectl -n $NS get pod "$w2" -o jsonpath='{.spec.nodeName}')
  r2=$(call "$act" b)
  kubectl uncordon "$n1" >/dev/null
  kubectl ate delete actor "$act" $A 2>&1 | q >/dev/null
  c1=$(echo "$r1" | grep -o 'count=[0-9]*'); c2=$(echo "$r2" | grep -o 'count=[0-9]*')
  b1=$(echo "$r1" | grep -o 'boot_id=[0-9a-f-]*'); b2=$(echo "$r2" | grep -o 'boot_id=[0-9a-f-]*')
  same=$([ -n "$b1" ] && [ "$b1" = "$b2" ] && echo yes || echo no)
  python3 -c "import sys;a=list(map(float,sys.argv[1:7]));print(f'run={sys.argv[7]} pool=$POOL cold_resume_s={a[1]-a[0]:.2f} sync_suspend_s={a[3]-a[2]:.2f} cross_node_resume_s={a[5]-a[4]:.2f} node1={sys.argv[8]} node2={sys.argv[9]} moved={sys.argv[8]!=sys.argv[9]} {sys.argv[10]}->{sys.argv[11]} same_boot_id={sys.argv[12]}')" $t0 $t1 $t2 $t3 $t4 $t5 "$act" "$n1" "$n2" "$c1" "$c2" "$same"
done
