#!/bin/bash
# P7b node loss: delete one microVM node's VM with no warning (no SIGTERM, no drain).
# Groups on node Y (docs/reference/api-guide.md "Eviction" and ResumeActor errors):
#   E: sync suspend just before (snapshot COMPLETED in GCS)   -> expect resume on another node from GCS, state kept
#   C: async suspend just before (upload ~5 min later)        -> docs: "If the node goes away before the upload
#      completes, the snapshot goes with it" -> expect resume CRASHED / FAILED_PRECONDITION, revert to older snapshot
#   D: still running                                          -> expect CRASHED, revert, work since last snapshot lost
# Needs all actors RUNNING. --snapshot-upload-delay is the default (not set in sub-install-p4.sh).
set -uo pipefail
source "$(dirname "$0")/lib.sh"
L=$W/loss; mkdir -p "$L"; exec > >(tee -a "$L/loss.log") 2>&1
echo "== P7b node loss $(ts)"
actor_map > "$L/map-before.csv"
Y=$(grep ',ACTOR_STATE_RUNNING,' "$L/map-before.csv" | cut -d, -f3 | sort | uniq -c | sort -rn | awk 'NR==1{print $2}')
grep ",ACTOR_STATE_RUNNING,$Y," "$L/map-before.csv" | cut -d, -f1 | sort > "$L/onY.txt"
sed -n '1,40p' "$L/onY.txt" > "$L/E.txt"; sed -n '41,80p' "$L/onY.txt" > "$L/C.txt"; sed -n '81,$p' "$L/onY.txt" > "$L/D.txt"
echo "node Y=$Y running there: $(wc -l < "$L/onY.txt") -> E(sync)=$(wc -l < "$L/E.txt") C(async)=$(wc -l < "$L/C.txt") D(running)=$(wc -l < "$L/D.txt")"
{ head -15 "$L/E.txt"; head -15 "$L/C.txt"; head -15 "$L/D.txt"; } > "$L/s-all.txt"
echo "-- sample before $(ts)"; sample pre "$L/s-all.txt" | tee "$L/sample-pre.csv"
NAMES="$L/E.txt" $P4/run.sh p7-loss-E-syncsuspend suspend p4 x -1 0 40 | tail -3
NAMES="$L/C.txt" $P4/run.sh p7-loss-C-asyncsuspend asuspend p4 x -1 0 40 | tail -3
TC=$(now)
INST=$(kubectl get node "$Y" -o jsonpath='{.spec.providerID}' | awk -F/ '{print $NF}')
ZONE=$(kubectl get node "$Y" -o jsonpath='{.metadata.labels.topology\.kubernetes\.io/zone}')
T0=$(now); echo "t0 delete VM $INST ($ZONE) $(ts), $(python3 -c "print(f'{$T0-$TC:.0f}')") s after the async suspends ended"
gcloud compute instances delete "$INST" --zone "$ZONE" --quiet > "$L/delete.log" 2>&1; echo "delete rc=$? $(ts)"
# watch: node state, D actors' state, until no D actor is RUNNING (or 30 min)
while :; do
  m=$(actor_map); ns=$(kubectl get node "$Y" --no-headers 2>/dev/null | awk '{print $2}')
  d=$(echo "$m" | grep -F -f "$L/D.txt" | cut -d, -f2 | sort | uniq -c | tr '\n' ' ')
  echo "$(ts) +$(python3 -c "print(f'{$(now)-$T0:.0f}')")s node=${ns:-gone} D: $d"
  echo "$m" | grep -F -f "$L/D.txt" | grep -q ',ACTOR_STATE_RUNNING,' || break
  python3 -c "import sys;sys.exit(0 if $(now)-$T0 < 1800 else 1)" || { echo "TIMEOUT 30 min"; break; }
  sleep 10
done
T1=$(now); echo "t1 no D actor RUNNING +$(python3 -c "print(f'{$T1-$T0:.0f}')")s"
actor_map > "$L/map-after.csv"
for g in E C D; do echo "$g: $(grep -F -f "$L/$g.txt" "$L/map-after.csv" | cut -d, -f2 | sort | uniq -c | tr '\n' ' ')"; done
grep -F -f "$L/D.txt" "$L/map-after.csv" | head -2

echo "-- recovery $(ts)"
NAMES="$L/E.txt" $P4/run.sh p7-loss-E-wake wake p4 x -1 0 40 300 | tail -4
NAMES="$L/C.txt" $P4/run.sh p7-loss-C-wake wake p4 x -1 0 40 300 | tail -6
actor_map > "$L/map-after-wake.csv"
grep -F -f <(cat "$L/C.txt" "$L/D.txt") "$L/map-after-wake.csv" | grep ',ACTOR_STATE_CRASHED,' | cut -d, -f1 > "$L/crashed.txt"
echo "crashed in C+D before revert: $(wc -l < "$L/crashed.txt")"; grep -F -f "$L/C.txt" "$L/map-after-wake.csv" | grep CRASHED | head -1
[ -s "$L/crashed.txt" ] && NAMES="$L/crashed.txt" $P4/run.sh p7-loss-revert revert p4 x -1 0 100 | tail -3
cat "$L/C.txt" "$L/D.txt" > "$L/CD.txt"
NAMES="$L/CD.txt" $P4/run.sh p7-loss-CD-wake wake p4 x -1 0 100 300 | tail -4
echo "-- sample after $(ts)"; sample post "$L/s-all.txt" | tee "$L/sample-post.csv"
python3 - "$L" <<'PY'
import sys,re
L=sys.argv[1]
pre={l.split(",")[1]:l.strip().split(",",2)[2] for l in open(f"{L}/sample-pre.csv")}
post={l.split(",")[1]:l.strip().split(",",2)[2] for l in open(f"{L}/sample-post.csv")}
c=lambda s:(int(m[1]) if (m:=re.search(r"count=(\d+)",s)) else None)
for g in "ECD":
    names=set(open(f"{L}/{g}.txt").read().split())&set(pre)
    kept=sum(1 for n in names if c(pre[n]) is not None and c(post.get(n,"")) == c(pre[n])+1)
    err=sum(1 for n in names if c(post.get(n,"")) is None)
    print(f"{g}: sampled={len(names)} state kept={kept} lost={len(names)-kept-err} no reply={err}")
PY
echo "node $Y now: $(kubectl get node "$Y" --no-headers 2>/dev/null | awk '{print $2}')"
