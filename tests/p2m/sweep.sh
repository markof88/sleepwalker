#!/bin/bash
# P2 memory-size sweep (18.12.2026). Run on the P2 cluster after install.sh + setup.sh (template p2g exists).
# Templates: p2g (counter, baseline) and p2m50/p2m200/p2m500 (same counter + 50/200/500 MB random filler, gen.py).
# Per template 300 actors, index ranges (same for every template, names are <template>-<index>):
#   0-19 single wake/sleep (conc 1) | 20-69 memory proof | 100-199 rush 100 (conc 100) | 200-299 recent | 70-99 spare
# Flow: templates -> create+prep all -> size -> 36 min wait (30 min detach delay, so tests wake from GCS only)
#       -> per template, small to big, 60 s apart: single, memory, rush, recent -> size, state.
# Memory proof: wake 20-69, GET /verify (agent re-hashes its filler, count 1), sleep; wake again (local copy),
#   GET /verify needs count>=2 and verify=ok. Rush block 100-199 is untouched since prep, so it is pure GCS.
# Guard: guard.sh sweep (reads p2-sweep-prep-<date>.csv, stops on disk >= 85 %, Postgres restart, failures).
set -uo pipefail
source "$(git rev-parse --show-toplevel)/tests/settings.env" >/dev/null 2>&1; [ -n "${KUBECONFIG:-}" ] || { echo "set KUBECONFIG in tests/settings.env"; exit 1; }
export PATH="$SW_BIN:$(gcloud info --format='value(installation.sdk_root)')/bin:$PATH"
D=$(cd "$(dirname "$0")" && pwd); P2=$D/../p2; R=$P2/run.sh; RAW=$SW_RESULTS; DT=$(date +%Y%m%d)
ATE=$SW_BIN/kubectl-ate-v1.1.0; TPLS="p2g p2m50 p2m200 p2m500"; ALL=$RAW/p2-sweep-prep-$DT.csv
WAIT=${WAIT:-2160}
echo "### sweep start $(date +%H:%M:%S)"
for mb in 50 200 500; do
  $ATE get actor-template p2m$mb -a p2 2>&1 | grep -qE "[0-9a-f]{8}-[0-9a-f]{4}-" && { echo "  template p2m$mb exists"; continue; }
  t0=$(date +%s); $ATE create actor-template -f $D/template-p2m$mb.yaml 2>&1 | grep -v '^Warning' | tail -1
  s=""; for i in $(seq 1 120); do s=$($ATE get actor-template p2m$mb -a p2 2>&1 | grep -v '^Warning' | tail -1); echo "$s" | grep -qiE "[0-9a-f]{8}-[0-9a-f]{4}-|error" && break; sleep 5; done
  echo "  template p2m$mb: $s ($(( $(date +%s)-t0 )) s)"; echo "$s" | grep -qi error && { echo "### ABORT template p2m$mb"; exit 1; }
done
for T in $TPLS; do
  TPL=$T $R sweep-create-$T create 0 299 100 120s | tail -1
  TPL=$T $R sweep-prep-$T prep 0 299 50 120s | tail -1 || { echo "### ABORT prep $T"; exit 1; }
  grep -v '^#' $RAW/p2-sweep-prep-$T-$DT.csv >> "$ALL"
done
$D/size.sh sweep-after-prep; $P2/state.sh sweep-after-prep
echo "### detach wait $WAIT s from $(date +%H:%M:%S)"; sleep "$WAIT"
for T in $TPLS; do
  echo "### tests $T $(date +%H:%M:%S)"
  TPL=$T $R sweep-$T-single-wake wake 0 19 1 | tail -1;  TPL=$T $R sweep-$T-single-sleep suspend 0 19 1 | tail -1
  TPL=$T $R sweep-$T-mem-wake wake 20 69 50 | tail -1
  MPATH=/verify python3 $P2/memcheck.py p2 $T 20 69 20 1 > $RAW/p2-sweep-$T-mem1-$DT.csv
  echo "  mem1 $T: $(grep -c 'verify=ok' $RAW/p2-sweep-$T-mem1-$DT.csv)/50 verify=ok"
  TPL=$T $R sweep-$T-mem-sleep suspend 20 69 50 | tail -1
  TPL=$T $R sweep-$T-mem-wake2 wake 20 69 50 | tail -1
  MPATH=/verify python3 $P2/memcheck.py p2 $T 20 69 20 2 > $RAW/p2-sweep-$T-mem2-$DT.csv 2> $RAW/p2-sweep-$T-mem2-$DT.err
  echo "  mem2 $T: $(tail -1 $RAW/p2-sweep-$T-mem2-$DT.err)"
  TPL=$T $R sweep-$T-mem-sleep2 suspend 20 69 50 | tail -1
  TPL=$T $R sweep-$T-rush-wake wake 100 199 100 | tail -1;  TPL=$T $R sweep-$T-rush-sleep suspend 100 199 100 | tail -1
  TPL=$T $R sweep-$T-recent-prime-wake wake 200 299 100 | tail -1;  TPL=$T $R sweep-$T-recent-prime-sleep suspend 200 299 100 | tail -1
  TPL=$T $R sweep-$T-recent-wake wake 200 299 100 | tail -1;  TPL=$T $R sweep-$T-recent-sleep suspend 200 299 100 | tail -1
  sleep 60
done
$D/size.sh sweep-end; $P2/state.sh sweep-end
echo "### sweep done $(date +%H:%M:%S)"
