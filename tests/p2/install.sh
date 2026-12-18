#!/bin/bash
# P2: Substrate v1.1.0 install on agents-substrate. Same flags as P3 (v1.0.1) except version, atespace p2 driver
# as bootstrap owner, and record dir. Bucket + IAM by substrate-gke setup-gcp below.
source "$(git rev-parse --show-toplevel)/tests/settings.env" >/dev/null 2>&1; export PATH="$(gcloud info --format='value(installation.sdk_root)')/bin:$PATH"; unset ATE_INSTALL_KIND
# v1.1.0 ate-setup does not create the bucket or IAM (operator-install.md). substrate-gke setup-gcp (42ebf43) does.
# Day 1 16.12: forgot this -> golden snapshot 412/Unavailable. Wait ~2 min after IAM before the first template.
( cd $SW_SUBSTRATE_GKE_SRC && PROJECT_ID=${SW_PROJECT} GCE_REGION=europe-west3 \
  go -C tools/setup-gcp run . create bucket --name ${SW_SNAP_BUCKET} && PROJECT_ID=${SW_PROJECT} GCE_REGION=europe-west3 \
  go -C tools/setup-gcp run . create iam --bucket ${SW_SNAP_BUCKET} --gke-nodes=false --atelet=false ) || exit 1
cd $SW_SUBSTRATE_SRC
echo "start $(date +%H:%M:%S)"
go run ./cmd/ate-setup deploy ate-system --context ${SW_KUBE_CONTEXT} \
  --image-repo ghcr.io/agent-substrate/substrate --image-tag v1.1.0 \
  --gcp-project-id ${SW_PROJECT} \
  --storage-bucket-name=${SW_SNAP_BUCKET} --snapshot-location=gs://${SW_SNAP_BUCKET}/snapshots/ \
  --snapshot-transfer-gsa-name=ate-snapshot-transfer \
  --credential-provider='{"name":"k8s.io"}' \
  --ingress-allowed-spiffe-ids=spiffe://cluster.local/ns/ate-system/sa/atenet-client \
  --ateapi-authz-bootstrap-owners=system:serviceaccount:ate-system:ate-client,system:serviceaccount:p2:driver \
  --cordon-system-infra-components --ateapi-postgres-storage-class=standard --sandbox-classes=gvisor \
  --rollout-timeout=10m --record-dir $SW_RESULTS/install-records-p2
echo "exit $? end $(date +%H:%M:%S)"
