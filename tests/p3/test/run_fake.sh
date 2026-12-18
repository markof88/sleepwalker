#!/bin/bash
# Dry-run of driver.py against fake_api.py. No cloud. Exits non-zero if an expectation fails.
set -uo pipefail
D=$(cd "$(dirname "$0")/.." && pwd); T=$(mktemp -d); PORT=18555
echo fake-token > $T/token; touch $T/ca.crt
python3 "$D/test/fake_api.py" $PORT & F=$!; trap 'kill $F' EXIT; sleep 0.5
export K8S_API=http://127.0.0.1:$PORT SA_DIR=$T SANDBOX_TEMPLATE=$D/sandbox.json APP_URL_FMT="http://127.0.0.1:$PORT/app/{ip}"
KEEP=$T; for ph in create prep wake get sleep wake delete; do python3 "$D/driver.py" $ph p3 c 0 9 10 20 > $T/$ph.csv; cat $T/$ph.csv >> $T/all.csv; done
python3 - $T/all.csv <<'PY'
import sys
rows=[l.rstrip("\n").split(",",8) for l in open(sys.argv[1]) if not l.startswith("#")]
by=lambda ph:[r for r in rows if r[0]==ph]
fail=[]
def chk(ok,msg):
    print(("ok   " if ok else "FAIL ")+msg); ok or fail.append(msg)
chk(all(r[6]=="0" for r in by("create")) and len(by("create"))==10, "create: 10 Ready")
pr=by("prep"); bad=[r[1] for r in pr if r[6]!="0"]
chk(bad==["c-00003"], f"prep: only c-00003 fails (got {bad})")
chk(all("reply=count=1" in r[8] and "snap_s=" in r[8] and "suspend_s=" in r[8] for r in pr if r[1]!="c-00003"), "prep: count=1 read, snapshot + suspend timed")
w=by("wake")[:10]
chk(all("restored=True reply=count=2" in r[8] for r in w if r[1]!="c-00003"), "wake 1: 9 restored with memory (count=2)")
chk(any(r[1]=="c-00003" and "restored=-" in r[8] and "reply=count=1" in r[8] for r in w), "wake 1: c-00003 (never slept, pod restarted) shows no restore and count=1")
chk(all("restored=True" in r[8] for r in by("get") if r[1]!="c-00003"), "get: PodRestored read")
w2=by("wake")[10:]
chk(all("restored=True reply=count=" in r[8] for r in w2 if r[1]!="c-00003") and len(w2)==10, "wake 2 after sleep: restored")
chk(all(r[6]=="0" for r in by("delete")), "delete: 10 gone")
sys.exit(1 if fail else 0)
PY
