#!/bin/bash
# usage: [TPL=p2g] run.sh <label> <phase> <first> <last> <concurrency> [retry e.g. 120s]   (TPL: template, 18.12 memory sweep)
# Runs the range in Jobs of at most CHUNK actors (default 50000: ~4 MB CSV, under GKE's 10 MB log rotation).
# CSV (same columns as P3/P4): results/raw/p2-<label>-<date>.csv
set -uo pipefail
L=$1; PH=$2; F=$3; LA=$4; C=$5; RT=${6:-0s}; CHUNK=${CHUNK:-50000}
D=$(cd "$(dirname "$0")" && pwd); R=$SW_RESULTS; OUT=$R/p2-$L-$(date +%Y%m%d).csv; : > "$OUT"
source "$(git rev-parse --show-toplevel)/tests/settings.env" >/dev/null 2>&1; export PATH="$SW_BIN:$(gcloud info --format='value(installation.sdk_root)')/bin:$PATH"
T0=$(date +%s); echo "== $L $PH $F-$LA conc=$C retry=$RT start $(date +%H:%M:%S)"
for ((s=F; s<=LA; s+=CHUNK)); do
  e=$(( s+CHUNK-1 < LA ? s+CHUNK-1 : LA ))
  J=p2-$(echo "$L" | tr -c 'a-z0-9\n' '-')-$s-$(date +%H%M%S)
  A=$(python3 -c 'import json,sys;print(json.dumps(sys.argv[1:]))' -phase "$PH" -atespace p2 -template "${TPL:-p2g}" -first "$s" -last "$e" -conc "$C" -retry "$RT")
  # 17.12: a failed apply (hidden by >/dev/null) left the loop below polling a Job that never existed. Retry, then fail.
  ok=0; for t in 1 2 3 4 5 6; do sed -e "s/JOBNAME/$J/" -e "s|args: ARGS|args: $A|" -e "s|P2DRIVER_IMAGE|$SW_P2DRIVER_IMAGE|" "$D/job.tmpl.yaml" | kubectl apply --request-timeout=30s -f - >/dev/null && { ok=1; break; }; echo "  apply $J failed (try $t)"; sleep 10; done
  [ $ok = 1 ] || { echo "  ABORT: cannot create $J"; exit 2; }
  st=""; for i in $(seq 1 10800); do st=$(kubectl --request-timeout=20s -n p2 get job/$J -o jsonpath='{.status.succeeded}/{.status.failed}' 2>/dev/null); [ "$st" != "/" ] && [ -n "$st" ] && break; sleep 2; done
  for t in 1 2 3 4 5; do kubectl --request-timeout=60s -n p2 logs job/$J -c driver > "$OUT.part" && break; sleep 10; done; cat "$OUT.part" >> "$OUT"; rm -f "$OUT.part"
  echo "  job $J $s-$e done $(date +%H:%M:%S) succeeded/failed=$st lines=$(grep -vc '^#' "$OUT")"
done
echo "== $L end $(date +%H:%M:%S) ($(( $(date +%s)-T0 )) s)"
python3 - "$OUT" <<'PY'
import sys
rows=[l.rstrip("\n").split(",",7) for l in open(sys.argv[1]) if not l.startswith("#") and l.count(",")>=7]
ok=[float(r[4]) for r in rows if r[6]=="0"]; bad=[r for r in rows if r[6]!="0"]
q=lambda v,p: sorted(v)[min(len(v)-1,int(p*len(v)))] if v else float("nan")
if rows:
    t0=min(float(r[2]) for r in rows); t1=max(float(r[3]) for r in rows)
    print(f"{sys.argv[1].split('/')[-1]}: n={len(rows)} ok={len(ok)} failed={len(bad)} p50={q(ok,.5):.2f}s p95={q(ok,.95):.2f}s p99={q(ok,.99):.2f}s max={max(ok) if ok else float('nan'):.2f}s retries={sum(int(r[5])-(2 if r[0]=='prep' else 1) for r in rows if r[6]=='0')} rate={len(ok)/max(t1-t0,1e-9):.1f}/s")
for r in bad[:5]: print("  FAIL", r[1], r[6], r[7])
PY
