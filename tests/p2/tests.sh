#!/bin/bash
# P2 rung tests only (after prep + detach wait). usage: tests.sh <label> <base-block e.g. 50000>
# Same steps as day.sh rung, plus: rush 1000 at conc 100 (fair vs P3) on a second block, and a "recent" rush:
# a third block is woken and slept, then woken again at once (local snapshot still on the node).
set -uo pipefail
source "$(git rev-parse --show-toplevel)/tests/settings.env" >/dev/null 2>&1; [ -n "${KUBECONFIG:-}" ] || { echo "set KUBECONFIG in tests/settings.env"; exit 1; }
export PATH="$SW_BIN:$(gcloud info --format='value(installation.sdk_root)')/bin:$PATH"  # auth plugin for kubectl-ate proxy (memcheck); 17.12 gate 0/50 without it
D=$(cd "$(dirname "$0")" && pwd); R=$D/run.sh; L=$1; B=$2
RS=$B; RE=$((B+999)); SS=$((B+1000)); SE=$((SS+19)); MS=$RS; ME=$((RS+49)); CS=$((B+2000)); CE=$((CS+999)); LS=$((B+4000)); LE=$((LS+999))
echo "### tests $L: rush $RS-$RE, single $SS-$SE, mem $MS-$ME, rush-c100 $CS-$CE, recent $LS-$LE  $(date +%H:%M:%S)"
$D/state.sh $L-before
$R $L-single-wake wake $SS $SE 1 | tail -1;  $R $L-single-sleep suspend $SS $SE 1 | tail -1
$R $L-mem-wake wake $MS $ME 50 | tail -1;  python3 $D/memcheck.py p2 p2g $MS $ME 20 1 | tail -2;  $R $L-mem-sleep suspend $MS $ME 50 | tail -1
$R $L-rush-wake wake $RS $RE 1000 | tail -1
python3 $D/memcheck.py p2 p2g $MS $ME 20 2 | tail -2
$R $L-rush-sleep suspend $RS $RE 1000 | tail -1
$R $L-c100-rush-wake wake $CS $CE 100 | tail -1;  $R $L-c100-rush-sleep suspend $CS $CE 100 | tail -1
$R $L-recent-prime-wake wake $LS $LE 100 | tail -1;  $R $L-recent-prime-sleep suspend $LS $LE 100 | tail -1
$R $L-recent-c100-rush-wake wake $LS $LE 100 | tail -1;  $R $L-recent-c100-rush-sleep suspend $LS $LE 100 | tail -1
$D/state.sh $L-end
echo "### tests $L done $(date +%H:%M:%S)"
