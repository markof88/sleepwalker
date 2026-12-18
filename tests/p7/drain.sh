#!/bin/bash
# P7a planned drain. Needs all p7a + p7b actors RUNNING (wake.sh).
# docs/reference/api-guide.md "Eviction": on drain each actor gets SIGTERM and 30 min; Substrate does not suspend it;
# not suspended -> CRASHED, work since the last snapshot lost. This script checks that with two kinds of actor:
#   p7a: no SIGTERM handler (exits)      -> expect CRASHED, counter back to the last snapshot
#   p7b: handler that does not exit, plus a "harness" that sync-suspends the p7b actors of the drained node
#        once the worker pod is terminating -> expect SUSPENDED, counter kept, sigterm=1
# The harness learns about the drain from the worker pod's deletionTimestamp, not from the actor's SIGTERM.
set -uo pipefail
source "$(dirname "$0")/lib.sh"
L=$W/drain; mkdir -p "$L"; exec > >(tee -a "$L/drain.log") 2>&1
echo "== P7a drain $(ts)"
actor_map > "$L/map-before.csv"
X=$(grep ',ACTOR_STATE_RUNNING,' "$L/map-before.csv" | cut -d, -f3 | sort | uniq -c | sort -rn | awk 'NR==1{print $2}')
[ -z "$X" ] && { echo "no running actors"; exit 1; }
grep ",ACTOR_STATE_RUNNING,$X," "$L/map-before.csv" | cut -d, -f1 | grep '^p7a-' > "$L/onX-a.txt"
grep ",ACTOR_STATE_RUNNING,$X," "$L/map-before.csv" | cut -d, -f1 | grep '^p7b-' > "$L/onX-b.txt"
grep ',ACTOR_STATE_RUNNING,' "$L/map-before.csv" | grep -v ",$X," | cut -d, -f1 > "$L/notX.txt"
head -20 "$L/onX-a.txt" > "$L/s-a.txt"; head -20 "$L/onX-b.txt" > "$L/s-b.txt"
grep '^p7a-' "$L/notX.txt" | head -5 > "$L/s-ctl.txt"; grep '^p7b-' "$L/notX.txt" | head -5 >> "$L/s-ctl.txt"
echo "node X=$X running there: p7a=$(wc -l < "$L/onX-a.txt") p7b=$(wc -l < "$L/onX-b.txt"); elsewhere $(wc -l < "$L/notX.txt")"
cat "$L/s-a.txt" "$L/s-b.txt" "$L/s-ctl.txt" > "$L/s-all.txt"
echo "-- sample before drain $(ts)"; sample pre "$L/s-all.txt" | tee "$L/sample-pre.csv"

WP=$(kubectl -n p4w get pods --field-selector spec.nodeName="$X" -o jsonpath='{.items[*].metadata.name}')
echo "worker pod(s) on X: $WP"
T0=$(now); echo "t0 drain start $(ts) ($T0)"
( kubectl drain "$X" --ignore-daemonsets --delete-emptydir-data --timeout=45m > "$L/drain-cmd.log" 2>&1; echo "drain rc=$? end $(now)" >> "$L/drain-cmd.log" ) &
DP=$!
# harness trigger: worker pod terminating (SIGTERM sent)
for i in $(seq 1 300); do
  dt=$(kubectl -n p4w get pod $WP -o jsonpath='{.metadata.deletionTimestamp}' 2>/dev/null); [ -n "$dt" ] && break; sleep 1
done
T1=$(now); echo "t1 worker terminating (deletionTimestamp $dt) +$(python3 -c "print(f'{$T1-$T0:.1f}')")s, harness starts"
NAMES="$L/onX-b.txt" $P4/run.sh p7-drain-harness-suspend suspend p4 x -1 0 100 > "$L/harness.out" 2>&1 &
HP=$!
# watch until the worker pod is gone and the drain is finished, log every 5 s
while :; do
  m=$(actor_map); g=$(kubectl -n p4w get pod $WP --no-headers 2>/dev/null | awk '{print $3}')
  a=$(echo "$m" | grep -F -f "$L/onX-a.txt" | cut -d, -f2 | sort | uniq -c | tr '\n' ' ')
  b=$(echo "$m" | grep -F -f "$L/onX-b.txt" | cut -d, -f2 | sort | uniq -c | tr '\n' ' ')
  echo "$(ts) +$(python3 -c "print(f'{$(now)-$T0:.0f}')")s worker=${g:-gone} p7a: $a| p7b: $b"
  if [ -z "$g" ] && ! kill -0 $DP 2>/dev/null; then break; fi
  python3 -c "import sys;sys.exit(0 if $(now)-$T0 < 2700 else 1)" || { echo "TIMEOUT 45 min"; break; }
  sleep 5
done
wait $HP; cat "$L/harness.out"; cat "$L/drain-cmd.log"
T2=$(now); echo "t2 worker gone + drain done +$(python3 -c "print(f'{$T2-$T0:.1f}')")s"
# crashed actors may take a moment after the pod is gone: wait until no onX actor is RUNNING/SUSPENDING
for i in $(seq 1 60); do actor_map > "$L/map-after.csv"; n=$(grep -F -f <(cat "$L/onX-a.txt" "$L/onX-b.txt") "$L/map-after.csv" | grep -cE 'RUNNING|SUSPENDING'); [ "$n" = 0 ] && break; sleep 5; done
echo "-- states after drain (onX)"; grep -F -f <(cat "$L/onX-a.txt" "$L/onX-b.txt") "$L/map-after.csv" | awk -F, '{print substr($1,1,3), $2}' | sort | uniq -c
grep -F -f "$L/onX-a.txt" "$L/map-after.csv" | head -2

echo "-- recovery $(ts): revert crashed, then wake all onX actors with retry 300 s"
grep -F -f <(cat "$L/onX-a.txt" "$L/onX-b.txt") "$L/map-after.csv" | grep ',ACTOR_STATE_CRASHED,' | cut -d, -f1 > "$L/crashed.txt"
[ -s "$L/crashed.txt" ] && NAMES="$L/crashed.txt" $P4/run.sh p7-drain-revert revert p4 x -1 0 100 | tail -3
cat "$L/onX-a.txt" "$L/onX-b.txt" > "$L/onX-all.txt"
NAMES="$L/onX-all.txt" $P4/run.sh p7-drain-rewake wake p4 x -1 0 100 300 | tail -4
echo "-- sample after recovery $(ts)"; sample post "$L/s-all.txt" | tee "$L/sample-post.csv"
python3 - "$L/sample-pre.csv" "$L/sample-post.csv" "$L/s-a.txt" "$L/s-b.txt" <<'PY'
import sys,re
pre={l.split(",")[1]:l.strip().split(",",2)[2] for l in open(sys.argv[1])}
post={l.split(",")[1]:l.strip().split(",",2)[2] for l in open(sys.argv[2])}
A=set(open(sys.argv[3]).read().split()); B=set(open(sys.argv[4]).read().split())
def c(s):
    m=re.search(r"count=(\d+) sigterm=(\d+)",s); return (int(m[1]),int(m[2])) if m else None
for grp,names in (("p7a on X",A),("p7b on X",B),("control",set(pre)-A-B)):
    kept=lost=err=0; terms=set()
    for n in names:
        a,b=c(pre.get(n,"")),c(post.get(n,""))
        if not a or not b: err+=1; continue
        terms.add(b[1]); kept+= b[0]==a[0]+1; lost+= b[0]!=a[0]+1
    print(f"{grp}: n={len(names)} state kept={kept} lost={lost} no reply={err} sigterm seen after wake={sorted(terms)}")
PY
kubectl uncordon "$X"; echo "uncordoned $X $(ts)"
