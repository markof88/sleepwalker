#!/usr/bin/env python3
# P5 driver: real kagent turns, run IN the cluster (Job in namespace kagent), kagent CLI v1.0.2 against
# kagent-controller:8083 directly (no port-forward, P4 lesson). Same turn parsing as Part 1 bench/k9.py.
# usage: driver.py create <agent> <n> <concurrency>            -> prints one session id per line (JSON lines)
#        driver.py turn <turn_no> <concurrency> <prompt_file>  -> reads /driver/sessions.txt, one turn per session
# Output: JSON lines on stdout, one per session/turn:
#   {phase, session, turn, state, t_start, t_end, wall_s, t_created, t_done, agent_s, input_tokens, output_tokens, error}
import concurrent.futures as cf, datetime as dt, json, os, subprocess, sys, time

K = [os.environ.get("KAGENT", "/tools/kagent"), "--api-url", "http://kagent-controller.kagent.svc:8083",
     "--gateway-url", "http://kagent-controller.kagent.svc:8083", "-n", "kagent", "--timeout", "15m"]
def ts(s): return dt.datetime.fromisoformat(s.replace("Z", "+00:00")).timestamp()
def run(args, timeout=1000):
    p = subprocess.run(K + args, capture_output=True, text=True, timeout=timeout)
    return p.returncode, p.stdout, p.stderr

def create(agent, _):
    t0 = time.time(); rc, out, err = run(["agent", "session", "create", "--agent", agent, "-o", "json"])
    rec = {"phase": "create", "t_start": t0, "t_end": time.time(), "rc": rc}
    try:
        s = json.loads(out); rec["session"] = s.get("session", s)["id"]
    except Exception:
        rec["error"] = (err or out).strip().replace("\n", " ")[:300]
    rec["wall_s"] = round(rec["t_end"] - t0, 3); return rec

def turn(sid, n, prompt):
    t0 = time.time(); rc, out, err = run(["agent", "invoke", "--session", sid, "--task", prompt, "-o", "json"])
    t1 = time.time(); rec = {"phase": "turn", "session": sid, "turn": n, "t_start": t0, "t_end": t1,
                             "wall_s": round(t1 - t0, 3), "rc": rc}
    try:
        task = json.loads(out)["task"]; md = task.get("metadata", {})
        created, done = ts(md["kagent.dev/a2a/task-created-at"]), ts(task["status"]["timestamp"])
        use = md.get("https://kagent.dev/extensions/usage/v1", {})
        rec.update(state=task["status"]["state"], t_created=created, t_done=done, agent_s=round(done - created, 3),
                   input_tokens=use.get("inputTokens"), output_tokens=use.get("outputTokens"), usage=use)
    except Exception as e:
        rec.update(state="ERROR", error=f"{type(e).__name__}: {(err or out).strip()[:300]}".replace("\n", " "))
    return rec

def main():
    mode = sys.argv[1]
    if mode == "create":
        agent, n, conc = sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
        jobs = [(create, (agent, i)) for i in range(n)]
    else:
        n, conc, prompt = int(sys.argv[2]), int(sys.argv[3]), open(sys.argv[4]).read().strip()
        sids = [l.strip() for l in open("/driver/sessions.txt") if l.strip()]
        jobs = [(turn, (s, n, prompt)) for s in sids]
    print(json.dumps({"phase": "start", "mode": sys.argv[1:], "t": time.time()}), flush=True)
    with cf.ThreadPoolExecutor(conc) as ex:
        for f in cf.as_completed([ex.submit(fn, *a) for fn, a in jobs]):
            print(json.dumps(f.result()), flush=True)
    print(json.dumps({"phase": "end", "t": time.time()}), flush=True)

if __name__ == "__main__":
    main()
