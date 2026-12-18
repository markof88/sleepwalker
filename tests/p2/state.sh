#!/bin/bash
# State after a rung: actors per state and DB size (read-only SQL in postgres-0), bucket objects/bytes, pod CPU/mem.
# usage: state.sh <label>   -> results/raw/p2-state-<label>-<date>.txt
set -uo pipefail
L=$1; OUT=$SW_RESULTS/p2-state-$L-$(date +%Y%m%d).txt
source "$(git rev-parse --show-toplevel)/tests/settings.env" >/dev/null 2>&1; export PATH="$SW_BIN:$(gcloud info --format='value(installation.sdk_root)')/bin:$PATH"
{
echo "== $L $(date +%H:%M:%S)"
kubectl -n ate-system exec postgres-0 -c postgres -- psql -U postgres -d atepg -Atc \
  "SET search_path=substrate; SELECT 'actors', count(*) FROM actors; SELECT 'db_bytes', pg_database_size('atepg'); SELECT 'actors_table_bytes', pg_total_relation_size('actors'); SELECT 'outbox_rows', count(*) FROM worker_outbox;" 2>&1
kubectl -n ate-system exec postgres-0 -c postgres -- df -B1 /var/lib/postgresql/data 2>&1 | tail -1
echo "-- bucket sample (full du took 44 min at 10k, 16.12): 20 random actors x actor count"; T=$(date +%s)
UIDS=$(kubectl -n ate-system exec postgres-0 -c postgres -- psql -U postgres -d atepg -Atc "SET search_path=substrate; SELECT uid FROM actors ORDER BY random() LIMIT 20" 2>/dev/null | grep -E '^[0-9a-f-]{36}$')
NA=$(kubectl -n ate-system exec postgres-0 -c postgres -- psql -U postgres -d atepg -Atc "SET search_path=substrate; SELECT count(*) FROM actors" 2>/dev/null | tail -1)
tb=0; to=0; n=0; for u in $UIDS; do l=$(gcloud storage ls -l -r "gs://${SW_SNAP_BUCKET}/snapshots/atespaces/p2/actors/$u/" 2>/dev/null | grep -E '^ *[0-9]+ ')
  b=$(echo "$l" | awk '{s+=$1} END{print s+0}'); o=$(echo "$l" | grep -c .); tb=$((tb+b)); to=$((to+o)); n=$((n+1)); done
[ $n -gt 0 ] && echo "sample n=$n bytes/actor=$((tb/n)) objects/actor=$(echo "scale=1; $to/$n" | bc) actors=$NA est_total_bytes=$((tb/n*NA)) est_objects=$((to*NA/n))"
echo "sample took $(( $(date +%s)-T )) s"
echo "-- top"; kubectl top pods -n ate-system --no-headers 2>&1 | grep -E "postgres|ate-api|ate-controller"; kubectl top nodes --no-headers 2>&1
} | tee "$OUT"
