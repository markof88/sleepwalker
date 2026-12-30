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
"$XP" composition render ../tests/workloadcluster-substrate-xr.yaml workloadcluster-composition.yaml functions.yaml \
  --observed-resources=../tests/workloadcluster-observed.yaml > "$t/sub.yaml"
for n in agents-substrate-ate-system-infra agents-substrate-ate-postgres agents-substrate-microvm-n4 agents-substrate-microvm-c4; do
  grep -q "^  name: $n$" "$t/sub.yaml" || { echo "missing NodePool $n in Substrate render"; exit 1; }
done
for s in "enableNestedVirtualization: true" "ate.dev/sandboxClass" "NO_MINOR_OR_NODE_UPGRADES" "podcertificaterequests" "hyperdisk-balanced"; do
  grep -q "$s" "$t/sub.yaml" || { echo "missing '$s' in Substrate render"; exit 1; }
done
"$XP" composition render ../tests/workloadcluster-sandbox-xr.yaml workloadcluster-composition.yaml functions.yaml \
  --observed-resources=../tests/workloadcluster-observed.yaml > "$t/sbx.yaml"
grep -q "^  name: agents-sandbox-gvisor-n4hm$" "$t/sbx.yaml" || { echo "missing gVisor NodePool in agent-sandbox render"; exit 1; }
for s in "type: GVISOR" "maxPodsPerNode: 256" "podSnapshotConfig:" "machineType: n4-highmem-4" "workloadPool:"; do
  grep -q "$s" "$t/sbx.yaml" || { echo "missing '$s' in agent-sandbox render"; exit 1; }
done
grep -A40 "^  name: agents-substrate-gvisor-spot$" "$t/sub.yaml" | grep -q "spot: true" || { echo "missing spot: true on the Spot pool"; exit 1; }
grep -A60 "^  name: agents-substrate-gvisor-spot$" "$t/sub.yaml" | grep -q "autoRepair: false" || { echo "missing autoRepair: false on the Spot pool"; exit 1; }
grep -A60 "^  name: agents-substrate-microvm-n4$" "$t/sub.yaml" | grep -q "autoRepair: true" || { echo "autoRepair default is not true"; exit 1; }
if grep -q "spot: true" "$t/wc.yaml" "$t/sbx.yaml"; then echo "spot set without workerPools[].spot"; exit 1; fi
if grep -q -E "GVISOR|podSnapshotConfig" "$t/sub.yaml"; then echo "agent-sandbox settings leaked into Substrate render"; exit 1; fi
if grep -q -E "GVISOR|podSnapshotConfig" "$t/wc.yaml"; then echo "agent-sandbox settings leaked into a plain cluster"; exit 1; fi
grep -q "securityGroup: gke-security-groups@example.com" "$t/sbx.yaml" || { echo "missing Google Groups for RBAC in agent-sandbox render"; exit 1; }
if grep -q "authenticatorGroupsConfig" "$t/wc.yaml"; then echo "Google Groups for RBAC set without rbacSecurityGroup"; exit 1; fi
if grep -q -E "ate.dev|NO_MINOR_OR_NODE_UPGRADES" "$t/wc.yaml"; then echo "Substrate settings leaked into a non-Substrate cluster"; exit 1; fi
for k in ConfigMap Profile; do grep -q "^kind: $k$" "$t/tn.yaml" || { echo "missing $k in TeamNamespace render"; exit 1; }; done
for k in Subnetwork Cluster NodePool SveltosCluster; do grep -q "^kind: $k$" "$t/wc.yaml" || { echo "missing $k in WorkloadCluster render"; exit 1; }; done
echo "render tests: pass"
