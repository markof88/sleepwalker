#!/bin/bash
# P4 morning rush step: wake actors 1..N at once (concurrency C), record states and nodes, then suspend them again.
N=$1; C=${2:-100}; D=$(cd "$(dirname "$0")" && pwd); R=$SW_RESULTS
source "$(git rev-parse --show-toplevel)/tests/settings.env" >/dev/null 2>&1; export PATH="$SW_BIN:$(gcloud info --format='value(installation.sdk_root)')/bin:$PATH"
echo "== rush $N (concurrency $C) $(date +%H:%M:%S)"
$D/run.sh rush$N${TAG:-}-wake wake p4 p4r 1 $N $C | tail -6
kubectl ate get actors -a p4 2>/dev/null | grep -v Warning | awk 'NR>1{print $4}' | sort | uniq -c
kubectl ate get workers 2>/dev/null | grep -v Warning | awk 'NR>1{print $4, $5, $6}'
kubectl get nodes -l cloud.google.com/gke-nodepool=agents-substrate-microvm-n4hm --no-headers | awk '{print $2}' | sort | uniq -c
$D/run.sh rush$N${TAG:-}-suspend suspend p4 p4r 1 $N $C | tail -4
