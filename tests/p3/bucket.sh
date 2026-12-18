#!/bin/bash
# P3 Pod snapshot bucket + IAM (GKE Pod snapshots docs; upstream 00-storageconfig.yaml). usage: bucket.sh create|delete
# Bucket: same region as the cluster, hierarchical namespace, uniform access, soft delete off, public access blocked.
# Readers/writers: the agent Pods' KSA p3/agent (Workload Identity principal) and the GKE service agent (deletes).
set -euo pipefail
source "$(git rev-parse --show-toplevel)/tests/settings.env" >/dev/null 2>&1
P=${SW_PROJECT}; B=${SW_PODSNAP_BUCKET}; REGION=europe-west3
N=$(gcloud projects describe $P --format='value(projectNumber)')
KSA="principal://iam.googleapis.com/projects/$N/locations/global/workloadIdentityPools/$P.svc.id.goog/subject/ns/p3/sa/agent"
case ${1:-} in
create)
  gcloud storage buckets create gs://$B --project=$P --location=$REGION --uniform-bucket-level-access \
    --enable-hierarchical-namespace --soft-delete-duration=0 --public-access-prevention
  gcloud storage buckets add-iam-policy-binding gs://$B --member="$KSA" --role=roles/storage.bucketViewer >/dev/null
  gcloud storage buckets add-iam-policy-binding gs://$B --member="$KSA" --role=roles/storage.objectUser >/dev/null
  gcloud storage buckets add-iam-policy-binding gs://$B \
    --member="serviceAccount:service-$N@container-engine-robot.iam.gserviceaccount.com" --role=roles/storage.objectUser >/dev/null
  gcloud storage buckets describe gs://$B --format='yaml(name,location,hierarchical_namespace,soft_delete_policy,uniform_bucket_level_access,public_access_prevention)'
  gcloud storage buckets get-iam-policy gs://$B --format=json | python3 -c 'import json,sys;[print(b["role"],m) for b in json.load(sys.stdin)["bindings"] for m in b["members"] if "storage.objectUser" in b["role"] or "bucketViewer" in b["role"]]';;
delete)
  gcloud storage rm -r gs://$B --quiet || true
  gcloud storage buckets list --project=$P --format='value(name)' | grep -x $B && echo "bucket still there" || echo "bucket gone";;
*) echo "usage: $0 create|delete"; exit 1;;
esac
