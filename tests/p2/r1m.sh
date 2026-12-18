#!/bin/bash
# P2 1M rung (17.12.2026). Same method as the clean r100k2 run: create conc 500, prep conc 500 (disk pacing),
# state, wait 36 min so every local snapshot is detached (default --snapshot-detach-delay 30m) and all test wakes
# come from GCS, then tests.sh on block 500000. Run guard.sh r1m and disklog.sh r1m next to it.
set -uo pipefail
source "$(git rev-parse --show-toplevel)/tests/settings.env" >/dev/null 2>&1; [ -n "${KUBECONFIG:-}" ] || { echo "set KUBECONFIG in tests/settings.env"; exit 1; }
export PATH="$SW_BIN:$(gcloud info --format='value(installation.sdk_root)')/bin:$PATH"  # auth plugin for kubectl-ate proxy (memcheck); 17.12 gate 0/50 without it
D=$(cd "$(dirname "$0")" && pwd); R=$D/run.sh; F=${F:-0}; LA=${LA:-999999}
echo "### r1m create+prep $F-$LA start $(date +%H:%M:%S)"
# 17.12 11:18: conc 500 filled worker disks 3.3 %/min (would hit 85 % before the first detach at ~30 min).
# Chunk 1 (0-49999) ran at 500 and is saved as p2-r1m-prep-c1; the rest runs with SKIP_CREATE=1 F=50000 PREP_C=200.
[ -z "${SKIP_CREATE:-}" ] && $R r1m-create create $F $LA 500 120s | tail -3
$R r1m-prep prep $F $LA ${PREP_C:-500} 120s | tail -3
$D/state.sh r1m-after-prep
echo "### detach wait 2160 s from $(date +%H:%M:%S)"; sleep 2160
$D/tests.sh r1m 500000
echo "### r1m done $(date +%H:%M:%S)"
