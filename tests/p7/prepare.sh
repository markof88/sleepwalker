#!/bin/bash
# P7 prepare: templates p7a + p7b, 500 actors each, prep (resume + sync suspend = snapshot in GCS), then wake all 1000.
# Needs: Substrate installed, WorkerPool p4 (../p4/setup.sh 1 6 50), driver RBAC (in setup.sh).
set -uo pipefail
source "$(dirname "$0")/lib.sh"
N=${1:-500}
# A fresh install has no atespaces; the template create fails with FailedPrecondition without it.
kubectl ate create atespace p4 2>&1 | grep -v '^Warning'
for v in a b; do kubectl ate create actor-template -f $P7/template-p7$v.yaml 2>&1 | grep -v '^Warning'; done
# No golden snapshot is configured, so template status stays empty: only check both templates exist. prep makes the snapshot.
kubectl ate get actor-templates -a p4 2>/dev/null | grep -v '^Warning'
[ $(kubectl ate get actor-templates -a p4 2>/dev/null | grep -cE ' p7[ab] ') -ge 2 ] || { echo "templates missing"; exit 1; }
for v in a b; do
  $P4/run.sh p7$v-create create p4 p7$v 1 $N 100 | tail -2
  $P4/run.sh p7$v-prep prep p4 p7$v 1 $N 100 300 | tail -3
done
for v in a b; do $P4/run.sh p7$v-wake wake p4 p7$v 1 $N 100 300 | tail -3; done
actor_map | cut -d, -f2,3 | sort | uniq -c
