#!/bin/bash
# P3 day-0 gate on agents-sandbox: 1 agent through create, prep (count=1, snapshot, suspend), wake, get.
# Pass = wake row has restored=True and reply count=2 (memory kept on N4 gVisor via GKE Pod snapshots).
set -uo pipefail
D=$(cd "$(dirname "$0")" && pwd)
source "$(git rev-parse --show-toplevel)/tests/settings.env" >/dev/null 2>&1; export PATH="$SW_BIN:$(gcloud info --format='value(installation.sdk_root)')/bin:$PATH"
sed "s/SNAPSHOT_BUCKET/${SW_PODSNAP_BUCKET}/" "$D/setup.yaml" | kubectl apply -f - | sed 's/^/  /'
for ph in create prep wake get; do "$D/run.sh" gate-$ph $ph p3 gate 0 0 1 600 | tail -2; done
R=$SW_RESULTS; W=$R/p3-gate-wake-$(date +%Y%m%d).csv
grep -v '^#' "$W"
grep -q 'restored=True' "$W" && grep -q 'reply=count=2' "$W" && echo "GATE PASS" || echo "GATE FAIL"
