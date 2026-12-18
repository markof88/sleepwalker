# P3 load driver for agent-sandbox v1.0.14 + GKE Pod snapshots. Same job as the P4 Substrate driver
# (tests/p4/driver.py): runs in the cluster, one CSV line per agent, same phases where they exist.
# Python stdlib only. Talks to the Kubernetes API with the pod's ServiceAccount token.
# Waits use shared watches (one stream per kind), not per-agent polling, so the driver adds no read load.
#
# usage: driver.py <phase> <namespace> <prefix> <first> <last> <concurrency> [timeout_seconds]
#   phase: create  POST Sandbox (Running), wait Ready
#          prep    GET / once (count=1), snapshot (trigger Complete + PodSnapshot Ready), Suspended, Pod gone
#          sleep   snapshot + Suspended + Pod gone, no GET (re-sleep after a wake)
#          wake    PATCH Running, wait Ready = the timed part; then read PodRestored and GET / (not timed)
#          get     state + PodRestored + GET / if running
#          delete  DELETE Sandbox, wait gone
#   first=-1: names from /driver/names.txt
# CSV: phase,name,start_unix,end_unix,seconds,attempts,rc,error,extra
#   attempts = API requests this agent's step sent, retries included (only connection errors and HTTP 429 retry)
#   extra (wake/get/prep): restored=<True|False|-> reply=<count=N ...> snap_s=<s> suspend_s=<s>
# The snapshot "sleep" promise is the same as Substrate's sync suspend: it returns only after the snapshot is
# durable in object storage (PodSnapshot Ready; restore uses only Ready snapshots).
import json, os, ssl, sys, threading, time, urllib.error, urllib.request, concurrent.futures as cf

API = os.environ.get("K8S_API", "https://kubernetes.default.svc")
SA = os.environ.get("SA_DIR", "/var/run/secrets/kubernetes.io/serviceaccount")
TOKEN = open(f"{SA}/token").read().strip()
CTX = ssl.create_default_context(cafile=f"{SA}/ca.crt") if API.startswith("https") else None
SBX, PSN = "apis/agents.x-k8s.io/v1beta1", "apis/podsnapshot.gke.io/v1"
TEMPLATE = os.environ.get("SANDBOX_TEMPLATE", "/driver/sandbox.json")  # pod template JSON (sandbox.json)

TRIES = threading.local(); WR = threading.local()  # TRIES.n: tries of one request; WR.n: all API requests of one agent

def req(method, path, body=None, ctype="application/json", timeout=60):
    """Retries only connection errors (status 0) and HTTP 429, up to 20 times; counts attempts per thread."""
    TRIES.n = 0
    while True:
        TRIES.n += 1; WR.n = getattr(WR, "n", 0) + 1; s, b = req1(method, path, body, ctype, timeout)
        if s not in (0, 429) or TRIES.n >= 20: return s, b
        time.sleep(min(2.0, 0.1 * TRIES.n))

def req1(method, path, body=None, ctype="application/json", timeout=60):
    data = json.dumps(body).encode() if body is not None else None
    r = urllib.request.Request(f"{API}/{path}", data=data, method=method,
                               headers={"Authorization": f"Bearer {TOKEN}", "Content-Type": ctype})
    try:
        with urllib.request.urlopen(r, context=CTX, timeout=timeout) as resp:
            return resp.status, json.loads(resp.read() or b"{}")
    except urllib.error.HTTPError as e:
        try: return e.code, json.loads(e.read() or b"{}")
        except Exception: return e.code, {}
    except Exception as e:
        return 0, {"message": f"{type(e).__name__}: {e}"[:150]}

class Watch:
    """LIST + WATCH one kind in one namespace; keeps the latest object per name; notifies waiters."""
    def __init__(self, path):
        self.path, self.objs, self.cv, self.ready = path, {}, threading.Condition(), threading.Event()
        threading.Thread(target=self.loop, daemon=True).start()
        if not self.ready.wait(60): raise SystemExit(f"watch {path}: no initial list")
    def loop(self):
        rv = None
        while True:
            if rv is None:
                s, lst = req("GET", self.path)
                if s != 200: time.sleep(1); continue
                with self.cv:
                    self.objs = {o["metadata"]["name"]: o for o in lst.get("items", [])}; self.cv.notify_all()
                rv = lst["metadata"]["resourceVersion"]; self.ready.set()
            url = f"{API}/{self.path}?watch=1&allowWatchBookmarks=true&resourceVersion={rv}&timeoutSeconds=300"
            r = urllib.request.Request(url, headers={"Authorization": f"Bearer {TOKEN}"})
            try:
                with urllib.request.urlopen(r, context=CTX, timeout=330) as resp:
                    for line in resp:
                        ev = json.loads(line); o = ev["object"]
                        if ev["type"] == "ERROR": rv = None; break  # 410 Gone: relist
                        rv = o["metadata"]["resourceVersion"]
                        if ev["type"] == "BOOKMARK": continue
                        with self.cv:
                            n = o["metadata"]["name"]
                            if ev["type"] == "DELETED": self.objs.pop(n, None)
                            else: self.objs[n] = o
                            self.cv.notify_all()
            except Exception:
                time.sleep(0.5)
    def wait(self, name, pred, timeout):
        end = time.time() + timeout
        with self.cv:
            while True:
                o = self.objs.get(name)
                if pred(o): return o
                left = end - time.time()
                if left <= 0: return None
                self.cv.wait(left)

def cond(o, t):
    for c in ((o or {}).get("status") or {}).get("conditions") or []:
        if c.get("type") == t: return c
    return {}

APP_URL = os.environ.get("APP_URL_FMT", "http://{ip}:80/")  # the fake API test points this at a local app

def http_get(ip, timeout=10):
    try:
        with urllib.request.urlopen(APP_URL.format(ip=ip), timeout=timeout) as r: return r.read().decode().strip()
    except Exception as e: return f"ERR {type(e).__name__}"

def main():
    phase, ns, prefix = sys.argv[1], sys.argv[2], sys.argv[3]
    first, last, conc = int(sys.argv[4]), int(sys.argv[5]), int(sys.argv[6])
    tmo = float(sys.argv[7]) if len(sys.argv) > 7 else 600.0
    sbx = Watch(f"{SBX}/namespaces/{ns}/sandboxes")
    pods = Watch(f"api/v1/namespaces/{ns}/pods")
    trg = Watch(f"{PSN}/namespaces/{ns}/podsnapshotmanualtriggers") if phase in ("prep", "sleep") else None
    snaps = Watch(f"{PSN}/namespaces/{ns}/podsnapshots") if phase in ("prep", "sleep") else None
    tmpl = json.load(open(TEMPLATE)) if phase == "create" else None

    def ready(o, gen=0):  # Ready=True computed for this spec generation or later (no stale Ready after a PATCH)
        c = cond(o, "Ready"); return c.get("status") == "True" and c.get("observedGeneration", 0) >= gen
    def not_ready(o, gen):
        c = cond(o, "Ready"); return o is not None and c.get("status") != "True" and c.get("observedGeneration", 0) >= gen
    def gone(o): return o is None
    def restored(name):
        c = cond(pods.objs.get(name), "PodRestored")
        return c.get("status", "-")
    def pod_ip(name): return ((pods.objs.get(name) or {}).get("status") or {}).get("podIP")

    def snapshot_and_suspend(name, t0):
        tn = f"{name}-{int(t0 * 1000)}"
        s, b = req("POST", f"{PSN}/namespaces/{ns}/podsnapshotmanualtriggers",
                   {"apiVersion": "podsnapshot.gke.io/v1", "kind": "PodSnapshotManualTrigger",
                    "metadata": {"name": tn, "namespace": ns}, "spec": {"targetPod": name}})
        if s != 201: return f"trigger HTTP {s} {b.get('message', '')}", None, None
        def done(o):
            c = cond(o, "Triggered")
            return c.get("status") == "True" and c.get("reason") == "Complete" or c.get("reason") in ("Failed", "Error")
        o = trg.wait(tn, done, tmo)
        if o is None: return "trigger timeout", None, None
        if cond(o, "Triggered").get("reason") != "Complete": return f"trigger {cond(o, 'Triggered').get('message', '')}", None, None
        sn = ((o.get("status") or {}).get("snapshotCreated") or {}).get("name")
        if not sn or snaps.wait(sn, lambda x: cond(x, "Ready").get("status") == "True", tmo) is None:
            return f"snapshot {sn} not Ready", None, None
        t_snap = time.time()
        s, b = req("PATCH", f"{SBX}/namespaces/{ns}/sandboxes/{name}", {"spec": {"operatingMode": "Suspended"}},
                   "application/merge-patch+json")
        if s != 200: return f"suspend HTTP {s} {b.get('message', '')}", t_snap, None
        if pods.wait(name, gone, tmo) is not None: return "pod not gone", t_snap, None
        gen = b["metadata"]["generation"]
        if sbx.wait(name, lambda o: not_ready(o, gen), tmo) is None: return "Ready not dropped", t_snap, None
        return "", t_snap, time.time()

    def one(i):
        name = i if isinstance(i, str) else f"{prefix}-{i:05d}"
        t0 = time.time(); err, extra = "", ""; WR.n = 0
        if phase == "create":
            body = {"apiVersion": "agents.x-k8s.io/v1beta1", "kind": "Sandbox",
                    "metadata": {"name": name, "namespace": ns}, "spec": {**tmpl, "operatingMode": "Running"}}
            s, b = req("POST", f"{SBX}/namespaces/{ns}/sandboxes", body)
            if s != 201: err = f"create HTTP {s} {b.get('message', '')}"
            elif sbx.wait(name, ready, tmo) is None: err = "not Ready"
        elif phase in ("prep", "sleep"):
            if phase == "prep":
                ip = pod_ip(name); extra = f"reply={http_get(ip) if ip else 'no-ip'}"
            err, ts, tsus = snapshot_and_suspend(name, t0)
            if ts: extra += f" snap_s={ts - t0:.3f}"
            if tsus: extra += f" suspend_s={tsus - ts:.3f}"
        elif phase == "wake":
            s, b = req("PATCH", f"{SBX}/namespaces/{ns}/sandboxes/{name}", {"spec": {"operatingMode": "Running"}},
                       "application/merge-patch+json")
            if s != 200: err = f"wake HTTP {s} {b.get('message', '')}"
            elif sbx.wait(name, lambda o: ready(o, b["metadata"]["generation"]), tmo) is None: err = "not Ready"
        elif phase == "get":
            o = sbx.objs.get(name)
            extra = f"mode={((o or {}).get('spec') or {}).get('operatingMode', 'absent')} ready={cond(o, 'Ready').get('status', '-')}"
        elif phase == "delete":
            s, b = req("DELETE", f"{SBX}/namespaces/{ns}/sandboxes/{name}")
            if s not in (200, 202, 404): err = f"delete HTTP {s} {b.get('message', '')}"
            elif sbx.wait(name, gone, tmo) is not None: err = "not gone"
        t1 = time.time()
        if phase in ("wake", "get") and not err:
            if phase == "wake": pods.wait(name, lambda o: cond(o, "Ready").get("status") == "True", 30)
            ip = pod_ip(name)
            extra = (extra + f" restored={restored(name)} reply={http_get(ip) if ip else 'no-ip'}").strip()
        err = " ".join(err.split()).replace(",", ";")[:160]; extra = " ".join(extra.split()).replace(",", ";")[:200]
        return f"{phase},{name},{t0:.3f},{t1:.3f},{t1 - t0:.3f},{WR.n if hasattr(WR, 'n') else 1},{1 if err else 0},{err},{extra}"

    items = [l.strip() for l in open("/driver/names.txt") if l.strip()] if first == -1 else range(first, last + 1)
    print(f"# {phase} {ns}/{prefix} {first}-{last} concurrency={conc} timeout={tmo}s start={time.time():.3f}", flush=True)
    with cf.ThreadPoolExecutor(conc) as ex:
        for line in ex.map(one, items): print(line, flush=True)
    print(f"# end={time.time():.3f}", flush=True)

if __name__ == "__main__":
    main()
