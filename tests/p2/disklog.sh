#!/bin/bash
# usage: disklog.sh <label>  - every 60 s: node fs used/capacity per Substrate worker node (kubelet stats summary).
# CSV: results/raw/p2-disk-<label>-<date>.csv  time,node,used_gb,cap_gb,pct
source "$(git rev-parse --show-toplevel)/tests/settings.env" >/dev/null 2>&1; [ -n "${KUBECONFIG:-}" ] || { echo "set KUBECONFIG in tests/settings.env"; exit 1; }
export PATH="$(gcloud info --format='value(installation.sdk_root)')/bin:$PATH"  # auth plugin; 17.12 no CSV without it
OUT=$SW_RESULTS/p2-disk-$1-$(date +%Y%m%d).csv
while true; do
  for n in $(kubectl --request-timeout=20s get pods -n ate-system -l app=atelet -o jsonpath='{range .items[*]}{.spec.nodeName}{"\n"}{end}' 2>/dev/null); do
    kubectl --request-timeout=20s get --raw "/api/v1/nodes/$n/proxy/stats/summary" 2>/dev/null | python3 -c '
import json,sys,time;d=json.load(sys.stdin);f=d["node"]["fs"]
print("%s,%s,%.1f,%.1f,%.0f"%(time.strftime("%H:%M:%S"),sys.argv[1][-4:],f["usedBytes"]/1e9,f["capacityBytes"]/1e9,100*f["usedBytes"]/f["capacityBytes"]))' "$n" >> "$OUT"
  done
  sleep 60
done
