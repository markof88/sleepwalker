#!/bin/bash
# Snapshot sizes: list every object in kagent's RustFS bucket (key, size, time) with the aws-cli image the chart
# already uses. Credentials come from the secret by reference, never printed. usage: sizes.sh <label>
set -uo pipefail
L=$1; R=$SW_RESULTS; OUT=$R/p5-objects-$L-$(date +%Y%m%d).json
source "$(git rev-parse --show-toplevel)/tests/settings.env" >/dev/null 2>&1; export PATH="$SW_BIN:$(gcloud info --format='value(installation.sdk_root)')/bin:$PATH"
N=p5-sizes-$(date +%H%M%S); NS=ate-system
SEC=$(kubectl -n $NS get secret kagent-rustfs-credentials -o jsonpath='{.data}' | python3 -c 'import json,sys;print(" ".join(sorted(json.load(sys.stdin))))')
echo "secret keys: $SEC"
cat <<YAML | kubectl apply -f - >/dev/null
apiVersion: v1
kind: Pod
metadata: {name: $N, namespace: $NS, labels: {app: p5-sizes}}
spec:
  restartPolicy: Never
  automountServiceAccountToken: false
  nodeSelector: {cloud.google.com/gke-nodepool: agents-kagent-system}
  containers:
  - name: ls
    image: amazon/aws-cli:2.38.5@sha256:c8156a0e74e13929a42d7e60f0d4e14e7d28d980cd21822505d4bff80e5460c1
    command: [aws, s3api, list-objects-v2, --bucket, ate-snapshots, --output, json]
    env:
    - {name: AWS_ACCESS_KEY_ID, valueFrom: {secretKeyRef: {name: kagent-rustfs-credentials, key: AWS_ACCESS_KEY_ID}}}
    - {name: AWS_SECRET_ACCESS_KEY, valueFrom: {secretKeyRef: {name: kagent-rustfs-credentials, key: AWS_SECRET_ACCESS_KEY}}}
    - {name: AWS_REGION, value: us-east-1}
    - {name: AWS_ENDPOINT_URL, value: "http://rustfs.ate-system.svc:9000"}
YAML
kubectl -n $NS wait --for=jsonpath='{.status.phase}'=Succeeded pod/$N --timeout=300s >/dev/null || kubectl -n $NS get pod $N
kubectl -n $NS logs $N > "$OUT"; kubectl -n $NS delete pod $N --wait=false >/dev/null
python3 - "$OUT" <<'PY'
import json,sys
d=json.load(open(sys.argv[1])); o=d.get("Contents",[])
print(f"objects={len(o)} total={sum(x['Size'] for x in o)/2**20:.1f} MiB (IsTruncated={d.get('IsTruncated')})")
for x in sorted(o,key=lambda x:-x["Size"])[:5]: print(f"  {x['Size']/2**20:9.2f} MiB {x['Key']}")
PY
