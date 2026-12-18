#!/bin/bash
# P2 ladder. usage: day.sh gate | rung <label> <first> <last>
#   gate: 100 actors through the full rung steps (driver, auth, memory proof) before any big run.
#   rung: create first..last, prep (wake + sync sleep = own memory snapshot), state, then with everything asleep:
#         single wake/sleep x20 (conc 1), memory sample 50 (count 1 before sleep), rush 1000 wake + memory check
#         count>=2 + rush 1000 sleep, state.
# Total asleep after a rung = last+1 (gate: own range 9000000+, deleted after). Rung blocks are taken from the middle of 0..last.
set -uo pipefail
source "$(git rev-parse --show-toplevel)/tests/settings.env" >/dev/null 2>&1; [ -n "${KUBECONFIG:-}" ] || { echo "set KUBECONFIG in tests/settings.env"; exit 1; }
export PATH="$SW_BIN:$(gcloud info --format='value(installation.sdk_root)')/bin:$PATH"  # auth plugin for kubectl-ate proxy (memcheck); 17.12 gate 0/50 without it
D=$(cd "$(dirname "$0")" && pwd); R=$D/run.sh
rung() {
  L=$1; F=$2; LA=$3; B=${4:-0}; T=$((LA-B+1)); M=$((B+T/2)); [ $T -lt 3000 ] && M=$B
  RS=$M; RE=$((M+999)); [ $RE -gt $LA ] && RE=$LA
  SS=$((RE+1)); SE=$((SS+19)); [ $SE -gt $LA ] && { SS=$F; SE=$((F+19)); }
  MS=$RS; ME=$((RS+49))
  echo "### rung $L: create+prep $F-$LA, total asleep after = $T, rush $RS-$RE, single $SS-$SE, mem $MS-$ME  $(date +%H:%M:%S)"
  $R $L-create create $F $LA 500 120s | tail -3
  $R $L-prep prep $F $LA 1000 120s | tail -3
  $D/state.sh $L-after-prep
  $R $L-single-wake wake $SS $SE 1 | tail -2;  $R $L-single-sleep suspend $SS $SE 1 | tail -2
  $R $L-mem-wake wake $MS $ME 50 | tail -2;  python3 $D/memcheck.py p2 p2g $MS $ME 20 1 | tail -2;  $R $L-mem-sleep suspend $MS $ME 50 | tail -2
  $R $L-rush-wake wake $RS $RE 1000 | tail -2
  python3 $D/memcheck.py p2 p2g $MS $ME 20 2 | tail -2
  $R $L-rush-sleep suspend $RS $RE 1000 | tail -2
  $D/state.sh $L-end
  echo "### rung $L done $(date +%H:%M:%S)"
}
case ${1:-} in
  gate) rung gate 9000000 9000099 9000000; $R gate-delete delete 9000000 9000099 100 | tail -2 ;;  # own range, deleted after
  rung) rung "$2" "$3" "$4" ;;
  *) echo "usage: day.sh gate | rung <label> <first> <last>"; exit 1 ;;
esac
