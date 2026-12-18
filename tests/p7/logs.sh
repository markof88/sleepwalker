#!/bin/bash
# logs.sh <label> <since e.g. 30m>: raw atelet + ateapi logs of the last <since> to results/raw (gzip)
source "$(dirname "$0")/lib.sh"
O=$R/p7-$1-logs-$DAY; mkdir -p "$O"
for p in $(kubectl -n ate-system get pods -o name | grep -E 'atelet|ateapi|api-'); do
  for c in $(kubectl -n ate-system get $p -o jsonpath='{.spec.containers[*].name}'); do
    kubectl -n ate-system logs $p -c $c --since=$2 --timestamps 2>/dev/null | gzip > "$O/${p#pod/}-$c.log.gz"; done; done
ls "$O" | wc -l; du -sh "$O"
