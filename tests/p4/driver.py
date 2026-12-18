# P4/P6 load driver. Runs in the cluster (namespace p4), calls ate-api-server directly with kubectl-ate
# (--endpoint, no port-forward: docs/guides/benchmarking.md "Running at scale").
# usage: driver.py <phase> <atespace> <template> <first> <last> <concurrency> [retry_seconds]
#   phase: create | prep (resume+sync suspend, makes the snapshot) | wake | suspend | asuspend (async) | revert | get | delete
#   first=-1: take the actor names from /driver/names.txt (one per line) instead of <template>-<first..last>
# One CSV line per actor: phase,name,start_unix,end_unix,seconds,attempts,rc,error
import subprocess, sys, time, concurrent.futures as cf
phase, ns, tmpl, first, last, conc = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4]), int(sys.argv[5]), int(sys.argv[6])
retry = float(sys.argv[7]) if len(sys.argv) > 7 else 0.0
import os
K = [os.environ.get("KATE", "/tools/kubectl-ate"), "--endpoint", "api.ate-system.svc:443", "--token-file", "/var/run/ate/token"]
def run(args):
    p = subprocess.run(K + args + ["-a", ns], capture_output=True, text=True, timeout=600)
    out = p.stdout if args[0] == "get" else p.stderr  # get: keep the state row from stdout
    err = " ".join((out.strip().splitlines() or [""])[-1].split()).replace(",", ";")[:160]
    return p.returncode, err
def one(i):
    name = i if isinstance(i, str) else f"{tmpl}-{i:05d}"
    steps = {"create": [["create", "actor", name, "--template", tmpl]],
             "prep": [["resume", "actor", name], ["suspend", "actor", name, "--mode=sync"]],
             "wake": [["resume", "actor", name]],
             "suspend": [["suspend", "actor", name, "--mode=sync"]],
             "asuspend": [["suspend", "actor", name, "--mode=async"]],
             "revert": [["revert", "actor", name]],
             "get": [["get", "actor", name]],
             "delete": [["delete", "actor", name]]}[phase]
    t0 = time.time(); attempts = 0; rc, err = 0, ""
    for s in steps:
        while True:
            attempts += 1; rc, err = run(s)
            if rc == 0 or retry <= 0 or "ResourceExhausted" not in err or time.time() - t0 > retry: break
            time.sleep(2)
        if rc != 0: break
    t1 = time.time()
    return f"{phase},{name},{t0:.3f},{t1:.3f},{t1-t0:.3f},{attempts},{rc},{err}"
print(f"# {phase} {ns}/{tmpl} {first}-{last} concurrency={conc} retry={retry}s start={time.time():.3f}", flush=True)
with cf.ThreadPoolExecutor(conc) as ex:
    items = [l.strip() for l in open("/driver/names.txt") if l.strip()] if first == -1 else range(first, last + 1)
    for line in ex.map(one, items): print(line, flush=True)
print(f"# end={time.time():.3f}", flush=True)
