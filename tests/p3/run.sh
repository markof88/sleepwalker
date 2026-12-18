#!/bin/bash
# usage: run.sh <label> <phase> <namespace> <prefix> <first> <last> <concurrency> [timeout_seconds]
# Starts one driver Job and waits; CSV goes to results/raw/p3-<label>-<date>.csv
set -uo pipefail
L=$1; shift; D=$(cd "$(dirname "$0")" && pwd); R=$SW_RESULTS; OUT=$R/p3-$L-$(date +%Y%m%d).csv
source "$(git rev-parse --show-toplevel)/tests/settings.env" >/dev/null 2>&1; export PATH="$SW_BIN:$(gcloud info --format='value(installation.sdk_root)')/bin:$PATH"
J=drv-$(echo "$L" | tr -c 'a-z0-9\n' '-')-$(date +%H%M%S)
# NAMES=<file> ships a Sandbox name list for first=-1 (driver.py)
kubectl -n p3 create configmap driver --from-file="$D/driver.py" --from-file="$D/sandbox.json" ${NAMES:+--from-file=names.txt="$NAMES"} --dry-run=client -o yaml | kubectl apply -f - >/dev/null
A=$(python3 -c 'import json,sys;print(json.dumps(sys.argv[1:]))' "$@")
sed -e "s/JOBNAME/$J/" -e "s|args: ARGS|args: $A|" "$D/job.tmpl.yaml" | kubectl apply -f - >/dev/null
echo "job $J started $(date +%H:%M:%S): $*"
for i in $(seq 1 1800); do st=$(kubectl -n p3 get job/$J -o jsonpath='{.status.succeeded}/{.status.failed}' 2>/dev/null); [ "$st" != "/" ] && [ -n "$st" ] && break; sleep 2; done
echo "job $J done $(date +%H:%M:%S) succeeded/failed=$st"
kubectl -n p3 logs job/$J -c driver > "$OUT"
python3 - "$OUT" <<'PY'
import sys,statistics as st
rows=[l.rstrip("\n").split(",",8) for l in open(sys.argv[1]) if not l.startswith("#") and l.count(",")>=8]
ok=[float(r[4]) for r in rows if r[6]=="0"]; bad=[r for r in rows if r[6]!="0"]
q=lambda v,p: sorted(v)[min(len(v)-1,int(p*len(v)))] if v else float("nan")
print(f"{sys.argv[1].split('/')[-1]}: n={len(rows)} ok={len(ok)} failed={len(bad)} p50={q(ok,.5):.2f}s p95={q(ok,.95):.2f}s p99={q(ok,.99):.2f}s max={max(ok) if ok else float('nan'):.2f}s retries={sum(int(r[5])-1 for r in rows)}")
for r in bad[:5]: print("  FAIL", r[1], r[7])
PY
