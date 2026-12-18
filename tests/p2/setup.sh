#!/bin/bash
# P2 setup on agents-substrate (from tests/p4/setup.sh): WorkerPool p2 in p2w, worker image v1.1.0.
# CLASS=gvisor (P3 fair run): WorkerPool p4 on the gVisor pool (ateworker-gvisor, SandboxConfig gvisor-default).
# Substrate books each actor's CPU LIMIT against the worker's CPU limit. 200 actors x 250m need 50 CPUs per worker:
# that is an overcommit of a 4 vCPU node, stated as such in the results.
# Sizes each worker from the real allocatable memory of one microVM node (minus DaemonSet requests), so the
# numbers in the article come from the node, not from a guess.
set -euo pipefail
WPN=$1; NODES=$2; WCPU=${3:-$((4/WPN))}; D=$(cd "$(dirname "$0")" && pwd)
source "$(git rev-parse --show-toplevel)/tests/settings.env" >/dev/null 2>&1; export PATH="$SW_BIN:$(gcloud info --format='value(installation.sdk_root)')/bin:$PATH"
CLASS=${CLASS:-microvm}; case $CLASS in microvm) CFG=microvm;; gvisor) CFG=gvisor-default;; *) echo "CLASS?"; exit 1;; esac
POOL=$(kubectl get nodes -o jsonpath='{range .items[*]}{.metadata.labels.cloud\.google\.com/gke-nodepool}{"\n"}{end}' | grep -- "-$CLASS-" | sort -u | head -1)
[ -z "$POOL" ] && { echo "no $CLASS node pool"; exit 1; }
N=$(kubectl get nodes -l cloud.google.com/gke-nodepool=$POOL -o jsonpath='{.items[0].metadata.name}')
ALLOC=$(kubectl get node $N -o jsonpath='{.status.allocatable.memory}')
DS=$(kubectl get pods -A --field-selector spec.nodeName=$N -o json | python3 -c '
import json,sys
u={"Ki":2**10,"Mi":2**20,"Gi":2**30,"k":1e3,"M":1e6,"G":1e9}
def b(s):
  for k,v in u.items():
    if s.endswith(k): return float(s[:-len(k)])*v
  return float(s)
t=0
for p in json.load(sys.stdin)["items"]:
  if any(o.get("kind")=="DaemonSet" for o in p["metadata"].get("ownerReferences",[])):
    for c in p["spec"]["containers"]: t+=b(c.get("resources",{}).get("requests",{}).get("memory","0"))
print(int(t))')
MEM=$(python3 -c "a='$ALLOC';import re;n=float(re.match(r'[0-9.]+',a).group());m={'Ki':2**10,'Mi':2**20,'Gi':2**30}.get(a[len(str(int(n))):],1);print(int((n*m-$DS)/$WPN*0.95/2**20))")
echo "pool=$POOL node=$N allocatable=$ALLOC daemonset_requests=$((DS/1048576))Mi -> worker memory ${MEM}Mi x $WPN per node"
[ "$CLASS" = microvm ] && echo "slots per worker at 128 MiB actor (+4 MiB +1 MiB overhead, 64 MiB reserved): $(( (MEM-64)*1024/(133*1024+128) ))"
kubectl apply -f $D/rbac.yaml >/dev/null
# Workers need an unconfined AppArmor profile, so they cannot live in the restricted driver namespace p2.
kubectl create namespace p2w --dry-run=client -o yaml | kubectl apply -f - >/dev/null
cat <<YAML | kubectl apply -f -
apiVersion: ate.dev/v1
kind: WorkerPool
metadata:
  name: p2
  namespace: p2w
  labels:
    workload: p2
spec:
  replicas: $((WPN*NODES))
  sandboxClasses:
  - name: $CLASS
    configRef:
      name: $CFG
  workerImage: ghcr.io/agent-substrate/substrate/ateworker-$CLASS:v1.1.0
  template:
    nodeSelector:
      cloud.google.com/gke-nodepool: $POOL
    resources:
      limits: {cpu: "$WCPU", memory: ${MEM}Mi}
      requests: {cpu: "$((3000/WPN))m", memory: ${MEM}Mi}
YAML
# Atespace + template with the v1.1.0 CLI (fresh install has no atespace: template create needs it first).
ATE=$SW_BIN/kubectl-ate-v1.1.0
$ATE create atespace p2 2>&1 | grep -v '^Warning' | tail -1
$ATE create actor-template -f $D/template-p2g.yaml 2>&1 | grep -v '^Warning' | tail -1
for i in $(seq 1 60); do s=$($ATE get actor-template p2g -a p2 2>&1 | grep -v '^Warning' | tail -1); echo "$s" | grep -qiE "[0-9a-f]{8}-[0-9a-f]{4}-|error" && break; sleep 5; done; echo "template: $s"
