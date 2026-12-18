#!/usr/bin/env python3
# P3 Substrate memory check, run AFTER the timed wake (not part of the timing), like the agent-sandbox driver's
# GET after PodRestored. For each actor: kubectl ate proxy actor <name> <port>:80, GET /, expect count>=2
# (count=1 was set in prep before the snapshot, so >=2 means the process memory came back).
# usage: memcheck.py <atespace> <template> <first> <last> [parallel] [min_count] > out.csv
import subprocess, sys, time, urllib.request, concurrent.futures as cf, queue
ns, tmpl, first, last = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
par = int(sys.argv[5]) if len(sys.argv) > 5 else 20
min_c = int(sys.argv[6]) if len(sys.argv) > 6 else 2  # prep: 1
ports = queue.Queue()
for p in range(21000, 21000 + par): ports.put(p)
def one(i):
    name = f"{tmpl}-{i:05d}"; port = ports.get(); body, err = "", ""
    pr = subprocess.Popen(["kubectl", "ate", "proxy", "actor", name, f"{port}:80", "-a", ns],
                          stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
    try:
        for _ in range(60):
            try:
                body = urllib.request.urlopen(f"http://127.0.0.1:{port}/", timeout=10).read().decode().strip(); break
            except Exception as e:
                err = str(e)[:80]; time.sleep(0.5)
    finally:
        pr.terminate()
        try: pr.wait(5)
        except Exception: pr.kill()
        ports.put(port)
    c = -1
    if body.startswith("count="):
        try: c = int(body.split()[0].split("=")[1])
        except ValueError: pass
    return name, c, (body if body else "ERR " + err).replace(",", ";")[:200]
print("name,count,reply")
ok = 0
with cf.ThreadPoolExecutor(par) as ex:
    for name, c, reply in ex.map(one, range(first, last + 1)):
        ok += c >= min_c; print(f"{name},{c},{reply}", flush=True)
print(f"# count>={min_c}: {ok}/{last - first + 1}", file=sys.stderr)
