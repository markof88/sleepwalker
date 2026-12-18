#!/bin/bash
# Collect "Restore/Checkpoint timing breakdown" records from EVERY atelet pod (kubectl logs ds/ picks only one pod).
# usage: atelet.sh <label> <since RFC3339>
set -uo pipefail
L=$1; SINCE=$2; R=$SW_RESULTS; OUT=$R/p5-atelet-$L-$(date +%Y%m%d).jsonl
source "$(git rev-parse --show-toplevel)/tests/settings.env" >/dev/null 2>&1; export PATH="$SW_BIN:$(gcloud info --format='value(installation.sdk_root)')/bin:$PATH"
: > "$OUT"
for p in $(kubectl -n ate-system get pods -o name | grep atelet); do
  kubectl -n ate-system logs "$p" -c atelet --since-time="$SINCE" 2>/dev/null | grep "timing breakdown" >> "$OUT"
done
# gVisor workers log their own checkpoint breakdown (ateworker-gvisor main.go:846 in upstream v1.0.1).
for p in $(kubectl -n kagent get pods -l ate.dev/worker-pool -o name 2>/dev/null); do
  kubectl -n kagent logs "$p" --all-containers --since-time="$SINCE" 2>/dev/null | grep "timing breakdown" >> "$OUT"
done
python3 - "$OUT" <<'PY'
import json,sys,collections
c=collections.Counter()
for l in open(sys.argv[1]):
    try: d=json.loads(l)
    except ValueError: continue
    c[(d.get("msg"), d.get("ate.snapshot.fidelity"))]+=1
for k,v in sorted(c.items(), key=str): print(f"  {v:5d} {k[0]} fidelity={k[1]}")
PY
