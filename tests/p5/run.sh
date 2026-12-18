#!/bin/bash
# usage: run.sh <label> <driver args...>   (ConfigMap p5-driver holds driver.py, turn*.txt, sessions.txt)
# Output: results/raw/p5-<label>-<date>.jsonl
set -uo pipefail
L=$1; shift; D=$(cd "$(dirname "$0")" && pwd); R=$SW_RESULTS; OUT=$R/p5-$L-$(date +%Y%m%d).jsonl
source "$(git rev-parse --show-toplevel)/tests/settings.env" >/dev/null 2>&1; export PATH="$SW_BIN:$(gcloud info --format='value(installation.sdk_root)')/bin:$PATH"
J=p5-$(echo "$L" | tr -c 'a-z0-9\n' '-')-$(date +%H%M%S)
S=$D/sessions.txt; [ -f "$S" ] || : > "$S"
kubectl -n kagent create configmap p5-driver --from-file=$D/driver.py --from-file=$D/turn1.txt --from-file=$D/turn2.txt \
  --from-file=$D/turn3.txt --from-file=sessions.txt=$S --dry-run=client -o yaml | kubectl apply -f - >/dev/null
A=$(python3 -c 'import json,sys;print(json.dumps(sys.argv[1:]))' "$@")
sed -e "s/JOBNAME/$J/" -e "s|args: ARGS|args: $A|" "$D/job.tmpl.yaml" | kubectl apply -f - >/dev/null
echo "job $J started $(date +%H:%M:%S): $*"
for i in $(seq 1 2700); do st=$(kubectl -n kagent get job/$J -o jsonpath='{.status.succeeded}/{.status.failed}' 2>/dev/null); [ "$st" != "/" ] && [ -n "$st" ] && break; sleep 2; done
echo "job $J done $(date +%H:%M:%S) succeeded/failed=$st"
kubectl -n kagent logs job/$J -c driver > "$OUT"
python3 - "$OUT" <<'PY'
import sys, json
rows=[json.loads(l) for l in open(sys.argv[1]) if l.startswith("{")]
rows=[r for r in rows if r.get("phase") in ("create","turn")]
q=lambda v,p: sorted(v)[min(len(v)-1,int(p*len(v)))] if v else float("nan")
ok=[r for r in rows if (r.get("state") in ("completed","TASK_STATE_COMPLETED") if r["phase"]=="turn" else "session" in r)]
w=[r["wall_s"] for r in ok]; a=[r["agent_s"] for r in ok if "agent_s" in r]
ti=sum(r.get("input_tokens") or 0 for r in ok); to=sum(r.get("output_tokens") or 0 for r in ok)
print(f"{sys.argv[1].split('/')[-1]}: n={len(rows)} ok={len(ok)} wall p50={q(w,.5):.2f}s p95={q(w,.95):.2f}s agent p50={q(a,.5):.2f}s tokens in={ti} out={to}")
for r in [r for r in rows if r not in ok][:5]: print("  FAIL", r.get("session"), r.get("state"), r.get("error","")[:160])
PY
