#!/bin/bash
# P1 batch: N actors wake, count=1, sync suspend; cordon node A and delete its worker; wake all actors that were
# on A again (now on B); each must answer count=2. Per-actor times in CSV.
set -uo pipefail
N=$1; PAR=${2:-10}; POOLB=${3:-n4}; export POOLB
source "$(git rev-parse --show-toplevel)/tests/settings.env" >/dev/null 2>&1
export PATH="$SW_BIN:$(gcloud info --format='value(installation.sdk_root)')/bin:$PATH"
A="-a ate-p1"; NS=ate-p1; OUT=${OUT:-/tmp/p1batch}; mkdir -p $OUT; rm -f $OUT/*
export A
step(){ # name phase
  local t0 t1 w n r
  t0=$(python3 -c 'import time;print(time.time())')
  case $2 in
    resume) kubectl ate resume actor "$1" $A >/dev/null 2>&1;;
    suspend) kubectl ate suspend actor "$1" $A --mode=sync >/dev/null 2>&1;;
  esac
  t1=$(python3 -c 'import time;print(time.time())')
  echo "$1,$2,$(python3 -c "print(f'{$t1-$t0:.3f}')")" >> $OUT/times.csv
}
export -f step; export OUT
names=$(for i in $(seq -w 1 $N); do echo b$(date +%H%M)-$i; done); echo "$names" > $OUT/names
for a in $names; do kubectl ate create actor $a $A --template p1b-$POOLB >/dev/null 2>&1; done
echo "created $N $(date +%H:%M:%S)"
T0=$(date +%s); echo "$names" | xargs -P $PAR -I{} bash -c 'step {} resume'; echo "wake-all $N in $(( $(date +%s)-T0 ))s"
kubectl ate get actors $A 2>/dev/null | grep -v Warning | awk 'NR>1{print $2, $4, $5}' > $OUT/placed1
grep -c RUNNING $OUT/placed1 | sed 's/^/running after wake: /'
for p in $(kubectl -n $NS get pods -l ate.dev/worker-pool=p1b-$POOLB -o jsonpath='{range .items[*]}{.metadata.name}={.spec.nodeName}{" "}{end}'); do echo $p; done > $OUT/workers1
cat $OUT/workers1
c1=0; for a in $names; do
  kubectl ate proxy actor $a 18333:80 $A >/dev/null 2>&1 & P=$!; r=""; for i in $(seq 1 20); do r=$(curl -s -m 5 localhost:18333/x) && [ -n "$r" ] && break; sleep 0.3; done; kill $P; wait $P 2>/dev/null
  echo "$r" | grep -q "count=1 " && c1=$((c1+1))
done; echo "count=1 after first wake: $c1 of $N"
T0=$(date +%s); echo "$names" | xargs -P $PAR -I{} bash -c 'step {} suspend'; echo "suspend-all in $(( $(date +%s)-T0 ))s"
NODEA=$(head -1 $OUT/workers1 | cut -d= -f2); WA=$(head -1 $OUT/workers1 | cut -d= -f1)
grep "/$WA$" $OUT/placed1 | awk '{print $1}' > $OUT/onA; echo "actors on node A ($NODEA): $(wc -l < $OUT/onA)"
kubectl cordon $NODEA >/dev/null; kubectl -n $NS delete pod $WA --wait=true >/dev/null 2>&1
T0=$(date +%s); cat $OUT/onA | xargs -P $PAR -I{} bash -c 'step {} resume'; echo "cross-node wake of $(wc -l < $OUT/onA) in $(( $(date +%s)-T0 ))s"
kubectl ate get actors $A 2>/dev/null | grep -v Warning | awk 'NR>1{print $2, $4, $5}' > $OUT/placed2
ok=0; bad=0; for a in $(cat $OUT/onA); do
  kubectl ate proxy actor $a 18333:80 $A >/dev/null 2>&1 & P=$!; r=""; for i in $(seq 1 20); do r=$(curl -s -m 5 localhost:18333/x) && [ -n "$r" ] && break; sleep 0.3; done; kill $P; wait $P 2>/dev/null
  echo "$r" | grep -q "count=2 " && ok=$((ok+1)) || { bad=$((bad+1)); echo "BAD $a: $r"; }
done; echo "memory kept (count=2) on moved actors: ok=$ok bad=$bad"
awk '{print $3}' $OUT/placed2 | sort | uniq -c
kubectl uncordon $NODEA >/dev/null
