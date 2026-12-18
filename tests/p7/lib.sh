# P7 helpers, sourced by the p7 scripts. Lab kubeconfig/gcloud only (env.sh).
source "$(git rev-parse --show-toplevel)/tests/settings.env" >/dev/null 2>&1
export PATH="$SW_BIN:$(gcloud info --format='value(installation.sdk_root)')/bin:$PATH"
P4=$SW_TESTS/p4; P7=$SW_TESTS/p7; R=$SW_RESULTS
DAY=$(date +%Y%m%d); W=$R/p7-work-$DAY; mkdir -p "$W"
now(){ python3 -c 'import time;print(f"{time.time():.3f}")'; }
ts(){ date +%H:%M:%S; }
# name,state,assigned_node,crash for every actor in atespace p4 (from -o json, status.assignedNode is the node
# of the worker or of the local snapshot)
actor_map(){
  kubectl ate get actors -a p4 -o json 2>/dev/null | python3 -c '
import json,sys
for a in json.load(sys.stdin).get("actors",[]):
    st=a.get("status",{}); c=json.dumps(st.get("crash",""),separators=(",",":")).replace(",",";")
    print(",".join([a["metadata"]["name"], st.get("state",""), st.get("assignedNode","-"), c]))'
}
# GET /<path> on one actor through kubectl ate proxy (same way as P1). Prints "count=N sigterm=M" or "ERR".
call(){
  kubectl ate proxy actor "$1" 18181:80 -a p4 >/dev/null 2>&1 & local P=$! r=""
  for i in $(seq 1 30); do r=$(curl -s -m 5 localhost:18181/$2) && [ -n "$r" ] && break; sleep 0.5; done
  kill $P 2>/dev/null; wait $P 2>/dev/null; echo "${r:-ERR}"
}
# sample <label> <names-file>: one GET per actor, CSV name,reply
sample(){ while read -r a; do echo "$1,$a,$(call "$a" "$1" | tr -d '\n')"; done < "$2"; }
