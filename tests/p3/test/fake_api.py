# Local fake of the parts of the Kubernetes API the P3 driver uses (no cloud, no cluster).
# Simulates agent-sandbox + GKE Pod snapshots with small delays:
#   Sandbox POST/PATCH/DELETE, Pods, PodSnapshotManualTrigger, PodSnapshot, LIST + WATCH for each.
#   A woken pod restores the count from the last Ready snapshot (PodRestored=True), else cold start (count 0).
#   Sandbox names ending in "-00003": the snapshot trigger fails (tests the error path).
# Also serves the counter app at /app/<pod-name> (driver APP_URL_FMT=http://127.0.0.1:<port>/app/{ip}).
# usage: python3 fake_api.py <port>
import json, sys, threading, time
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler

LOCK = threading.Condition(); RV = [0]; EVENTS = []   # (rv, kind, type, obj)
STORE = {"sandboxes": {}, "pods": {}, "podsnapshotmanualtriggers": {}, "podsnapshots": {}}
COUNT = {}; SNAPCOUNT = {}                              # live counter per pod; saved counter per sandbox

def emit(kind, typ, obj):
    with LOCK:
        RV[0] += 1; obj["metadata"]["resourceVersion"] = str(RV[0])
        if typ == "DELETED": STORE[kind].pop(obj["metadata"]["name"], None)
        else: STORE[kind][obj["metadata"]["name"]] = obj
        EVENTS.append((RV[0], kind, typ, json.loads(json.dumps(obj)))); LOCK.notify_all()

def later(s, f, *a): threading.Timer(s, f, a).start()
def cond(t, st, reason="", msg=""): return {"type": t, "status": st, "reason": reason, "message": msg,
                                          "lastTransitionTime": time.strftime("%Y-%m-%dT%H:%M:%SZ")}
def set_ready(name, st):
    o = STORE["sandboxes"].get(name)
    if o:
        o = json.loads(json.dumps(o)); c = cond("Ready", st); c["observedGeneration"] = o["metadata"]["generation"]
        o.setdefault("status", {})["conditions"] = [c]; emit("sandboxes", "MODIFIED", o)

def start_pod(name):
    restored = name in SNAPCOUNT
    COUNT[name] = SNAPCOUNT.get(name, 0)
    pod = {"metadata": {"name": name}, "status": {"podIP": name, "conditions": [cond("Ready", "True")]
           + ([cond("PodRestored", "True", "", f"restored from snapshot {name}-snap")] if restored else [])}}
    emit("pods", "ADDED", pod); later(0.05, set_ready, name, "True")

def stop_pod(name):
    p = STORE["pods"].get(name)
    if p: emit("pods", "DELETED", p)
    set_ready(name, "False")

def finish_trigger(tn, target):
    t = json.loads(json.dumps(STORE["podsnapshotmanualtriggers"][tn]))
    if target.endswith("-00003"):
        t["status"] = {"conditions": [cond("Triggered", "False", "Failed", "simulated failure")]}
        emit("podsnapshotmanualtriggers", "MODIFIED", t); return
    sn = f"{tn}-snap"; SNAPCOUNT[target] = COUNT.get(target, 0)
    emit("podsnapshots", "ADDED", {"metadata": {"name": sn}, "status": {"conditions": [cond("Ready", "False")]}})
    t["status"] = {"snapshotCreated": {"name": sn}, "conditions": [cond("Triggered", "True", "Complete")]}
    emit("podsnapshotmanualtriggers", "MODIFIED", t)
    later(0.1, lambda: emit("podsnapshots", "MODIFIED", {"metadata": {"name": sn}, "status": {"conditions": [cond("Ready", "True")]}}))

class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.0"
    def log_message(self, *a): pass
    def kind(self): return self.path.split("?")[0].rstrip("/").split("/")[-1] if self.path.split("?")[0].split("/")[-1] in STORE else self.path.split("?")[0].split("/")[-2]
    def send(self, code, obj):
        b = json.dumps(obj).encode(); self.send_response(code); self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def body(self): return json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
    def do_GET(self):
        if self.path.startswith("/app/"):
            n = self.path.split("/")[2]
            if n not in STORE["pods"]: return self.send(503, {})
            COUNT[n] += 1; b = f"count={COUNT[n]}\n".encode(); self.send_response(200); self.end_headers(); self.wfile.write(b); return
        k = self.kind()
        if "watch=1" not in self.path:
            with LOCK: return self.send(200, {"metadata": {"resourceVersion": str(RV[0])}, "items": list(STORE[k].values())})
        rv = int(self.path.split("resourceVersion=")[1].split("&")[0]); end = time.time() + 5
        self.send_response(200); self.send_header("Content-Type", "application/json"); self.end_headers()
        while time.time() < end:
            with LOCK:
                evs = [e for e in EVENTS if e[0] > rv and e[1] == k]
                if not evs: LOCK.wait(0.5); continue
            try:
                for r, _, typ, o in evs:
                    self.wfile.write((json.dumps({"type": typ, "object": o}) + "\n").encode()); rv = r
                self.wfile.flush()
            except (BrokenPipeError, ConnectionResetError): return  # driver exited
    def do_POST(self):
        k, b = self.kind(), self.body(); n = b["metadata"]["name"]
        if n in STORE[k]: return self.send(409, {"message": "AlreadyExists"})
        b["metadata"]["generation"] = 1; emit(k, "ADDED", b)
        if k == "sandboxes": later(0.2, start_pod, n)
        if k == "podsnapshotmanualtriggers": later(0.3, finish_trigger, n, b["spec"]["targetPod"])
        self.send(201, b)
    def do_PATCH(self):
        n = self.path.split("?")[0].split("/")[-1]; b = self.body()
        o = STORE["sandboxes"].get(n)
        if not o: return self.send(404, {"message": "NotFound"})
        o = json.loads(json.dumps(o)); mode = b["spec"]["operatingMode"]; o["spec"]["operatingMode"] = mode
        o["metadata"]["generation"] += 1  # spec change bumps generation (CRD with status subresource)
        emit("sandboxes", "MODIFIED", o)
        later(0.1, stop_pod if mode == "Suspended" else start_pod, n); self.send(200, o)
    def do_DELETE(self):
        n = self.path.split("?")[0].split("/")[-1]; o = STORE["sandboxes"].get(n)
        if not o: return self.send(404, {"message": "NotFound"})
        stop_pod(n); later(0.1, lambda: emit("sandboxes", "DELETED", STORE["sandboxes"][n])); self.send(200, o)

ThreadingHTTPServer.request_queue_size = 1024  # default 5 resets connections at 200 parallel clients
ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
