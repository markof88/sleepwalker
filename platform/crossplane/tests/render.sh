#!/usr/bin/env bash
# Local composition tests (Crossplane docs, "Test a composition"): no control plane needed, functions run
# in Docker. Fails if a render fails or an expected resource is missing.
set -euo pipefail
cd "$(dirname "$0")/../apis"
XP=${XP:-crossplane}
t=$(mktemp -d)
"$XP" composition render ../tests/teamnamespace-xr.yaml teamnamespace-composition.yaml functions.yaml > "$t/tn.yaml"
"$XP" composition render ../tests/workloadcluster-xr.yaml workloadcluster-composition.yaml functions.yaml \
  --observed-resources=../tests/workloadcluster-observed.yaml > "$t/wc.yaml"
for k in ConfigMap Profile; do grep -q "^kind: $k$" "$t/tn.yaml" || { echo "missing $k in TeamNamespace render"; exit 1; }; done
for k in Subnetwork Cluster NodePool SveltosCluster; do grep -q "^kind: $k$" "$t/wc.yaml" || { echo "missing $k in WorkloadCluster render"; exit 1; }; done
echo "render tests: pass"
