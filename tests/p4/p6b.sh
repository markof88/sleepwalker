#!/bin/bash
# P6b: start from a scaled-down pool (2 nodes, 2 workers), then at t0 scale WorkerPool to 6 and wake 500 with retry.
# Logs when nodes and workers arrive. Retry = driver retries ResourceExhausted every 2 s up to 300 s.
source "$(git rev-parse --show-toplevel)/tests/settings.env" >/dev/null 2>&1; export PATH="$SW_BIN:$(gcloud info --format='value(installation.sdk_root)')/bin:$PATH"
D=$(cd "$(dirname "$0")" && pwd)
nodes(){ kubectl get nodes -l cloud.google.com/gke-nodepool=agents-substrate-microvm-n4hm --no-headers 2>/dev/null | grep -c " Ready"; }
for i in $(seq 1 150); do [ "$(nodes)" -le 2 ] && break; sleep 10; done
echo "pool at $(nodes) nodes $(date +%H:%M:%S)"
T0=$(date +%s); echo "t0 $(date +%H:%M:%S): scale WorkerPool to 6 + wake 500 with retry 300 s"
kubectl -n p4w scale workerpool p4 --replicas=6 >/dev/null
$D/run.sh p6b-wake500-retry wake p4 p4r 1 500 100 300 > /tmp/p6b-run.$$ 2>&1 &
RP=$!; last=""
while kill -0 $RP 2>/dev/null; do
  w=$(kubectl -n p4w get pods -l ate.dev/worker-pool=p4 --no-headers 2>/dev/null | grep -c " 1/1 *Running")
  r=$(kubectl ate get actors -a p4 2>/dev/null | grep -c RUNNING)
  l="nodes=$(nodes) workers_ready=$w actors_running=$r"; [ "$l" != "$last" ] && echo "t+$(( $(date +%s)-T0 ))s $l" && last=$l
  sleep 5
done
cat /tmp/p6b-run.$$; rm -f /tmp/p6b-run.$$
