"""Narrow intent tool for the sleepwalker platform (MCP server, stdio).

The agent never writes YAML and never touches git. It fills fixed fields; this server renders the
TeamNamespace file from a fixed template and opens a PR as the GitHub App "sleepwalker-agent".
What happens next is not the agent's call: CI (Kyverno + merge-gate) and CODEOWNERS decide.

Config (env, never in the repo): SLEEPWALKER_APP_CLIENT_ID, SLEEPWALKER_APP_KEY (path to the .pem).
"""
from __future__ import annotations

import base64
import json
import os
import re
import secrets
import time
import urllib.error
import urllib.request
from typing import Annotated, Literal

import jwt  # PyJWT
from pydantic import ConfigDict, Field

from mcp.server import MCPServer
from mcp.server.mcpserver.exceptions import ToolError
from mcp.server.mcpserver.tools import Tool

REPO = "markof88/sleepwalker"          # fixed: the agent cannot choose a repo
API = "https://api.github.com"
NS_DIR = "platform/namespaces"
CLUSTER_DIR = "platform/clusters"
DNS = r"^[a-z0-9]([-a-z0-9]*[a-z0-9])?$"

# ---------- GitHub access as the App (short-lived installation token per call) ----------
def _req(method: str, path: str, token: str, body: dict | None = None, auth: str = "token") -> dict | list:
    r = urllib.request.Request(API + path, method=method,
                               data=json.dumps(body).encode() if body is not None else None,
                               headers={"Authorization": f"{auth} {token}",
                                        "Accept": "application/vnd.github+json",
                                        "X-GitHub-Api-Version": "2022-11-28"})
    for attempt in (1, 2, 3):
        try:
            with urllib.request.urlopen(r, timeout=30) as resp:
                data = resp.read()
                return json.loads(data) if data else {}
        except urllib.error.HTTPError as e:
            if e.code >= 500 and attempt < 3:   # GitHub API returned 503/504 now and then (10.12.2026)
                time.sleep(2 * attempt)
                continue
            raw = e.read()
            try:
                msg = json.loads(raw).get("message", "")
            except ValueError:
                msg = raw[:200].decode(errors="replace")
            raise ToolError(f"GitHub {method} {path} failed: {e.code} {msg}")
    raise AssertionError("unreachable")


def _setting(name: str) -> str:
    # Claude Code passes "${VAR}" through unexpanded when VAR is unset, so treat that as missing too.
    v = os.environ.get(name, "")
    if not v or v.startswith("${"):
        raise ToolError(f"{name} is not set; source the lab env before starting Claude Code")
    return v


def _token() -> str:
    cid = _setting("SLEEPWALKER_APP_CLIENT_ID")
    try:
        with open(os.path.expanduser(_setting("SLEEPWALKER_APP_KEY"))) as f:
            key = f.read()
    except OSError as e:
        raise ToolError(f"cannot read the App key file: {e.strerror}") from None
    now = int(time.time())
    app_jwt = jwt.encode({"iat": now - 60, "exp": now + 540, "iss": cid}, key, algorithm="RS256")
    inst = _req("GET", f"/repos/{REPO}/installation", app_jwt, auth="Bearer")
    tok = _req("POST", f"/app/installations/{inst['id']}/access_tokens", app_jwt,
               {"repositories": [REPO.split("/")[1]]}, auth="Bearer")
    return tok["token"]


def _file(path: str, token: str, ref: str = "main") -> str | None:
    try:
        d = _req("GET", f"/repos/{REPO}/contents/{path}?ref={ref}", token)
    except ToolError as e:
        if " 404 " in str(e):
            return None
        raise
    return base64.b64decode(d["content"]).decode()


def _clusters(token: str) -> dict[str, str]:
    """name -> environment, read from git (the same source the merge-gate uses)."""
    out = {}
    for f in _req("GET", f"/repos/{REPO}/contents/{CLUSTER_DIR}?ref=main", token):
        if not f["name"].endswith(".yaml"):
            continue
        text = _file(f["path"], token) or ""
        name = re.search(r"^  name: (\S+)$", text, re.M)
        env = re.search(r"^  environment: (\S+)$", text, re.M)
        if name:
            out[name.group(1)] = env.group(1) if env else "unknown"
    return out


# ---------- the template: values are validated by the schema and JSON-quoted ----------
def render(name: str, team: str, cluster: str, size: str, groups: list[str]) -> str:
    q = json.dumps  # a JSON string is a valid YAML double-quoted scalar
    lines = ["apiVersion: platform.sleepwalker.dev/v1alpha1", "kind: TeamNamespace", "metadata:",
             f"  name: {q(name)}", "  namespace: clusters", "spec:", f"  team: {q(team)}",
             f"  cluster: {q(cluster)}", f"  size: {q(size)}", "  access:", "    groups:"]
    lines += [f"      - {q(g)}" for g in groups]
    return "\n".join(lines) + "\n"


# ---------- tools ----------
def list_clusters() -> dict[str, str]:
    """List workload clusters a namespace can be requested on, with their environment (dev or prod)."""
    return _clusters(_token())


def request_namespace(
    team: Annotated[str, Field(pattern=DNS, max_length=30, description="Team name, lowercase, e.g. payments.")],
    suffix: Annotated[str, Field(pattern=DNS, max_length=20, description="Short purpose, e.g. dev or batch. Namespace becomes <team>-<suffix>.")],
    cluster: Annotated[str, Field(pattern=DNS, max_length=40, description="Target cluster, from list_clusters.")],
    size: Annotated[Literal["S", "M", "L"], Field(description="Quota class. S is standard; M and L need a human approval.")],
    groups: Annotated[list[Annotated[str, Field(pattern=r"^[a-z0-9][a-z0-9._-]{0,63}$")]],
                      Field(min_length=1, max_length=5, description="Groups that get edit access in the namespace.")],
) -> dict[str, str]:
    """Request a namespace for a team. Opens a pull request; it is merged automatically only if the
    platform policy says it is standard, otherwise a human must approve. Returns the PR URL."""
    token = _token()
    name = f"{team}-{suffix}"
    clusters = _clusters(token)
    if cluster not in clusters:
        raise ToolError(f"unknown cluster {cluster!r}; known: {sorted(clusters)}")
    path = f"{NS_DIR}/{name}.yaml"
    if _file(path, token) is not None:
        raise ToolError(f"namespace {name} already exists ({path})")
    for open_pr in _req("GET", f"/repos/{REPO}/pulls?state=open&per_page=100", token):
        if open_pr["head"]["ref"].startswith(f"request/ns-{name}-"):
            raise ToolError(f"namespace {name} is already requested: {open_pr['html_url']}")
    branch = f"request/ns-{name}-{secrets.token_hex(3)}"
    base = _req("GET", f"/repos/{REPO}/git/ref/heads/main", token)["object"]["sha"]
    _req("POST", f"/repos/{REPO}/git/refs", token, {"ref": f"refs/heads/{branch}", "sha": base})
    title = f"request: namespace {name} ({size}, {cluster})"
    _req("PUT", f"/repos/{REPO}/contents/{path}", token, {
        "message": title, "branch": branch,
        "content": base64.b64encode(render(name, team, cluster, size, groups).encode()).decode()})
    pr = _req("POST", f"/repos/{REPO}/pulls", token, {
        "title": title, "head": branch, "base": "main",
        "body": "Opened by the sleepwalker-agent intent tool. Policy decides: standard requests merge "
                "after checks, others wait for a human approval."})
    _req("POST", "/graphql", token, {"query": "mutation($id:ID!){enablePullRequestAutoMerge(input:{pullRequestId:$id,mergeMethod:MERGE}){clientMutationId}}",
                                      "variables": {"id": pr["node_id"]}})
    return {"pr": pr["html_url"], "namespace": name, "cluster_environment": clusters[cluster]}


def request_status(pr_number: Annotated[int, Field(ge=1)]) -> dict[str, object]:
    """Status of a request PR: merged, waiting for a human, blocked by policy, or checks still running."""
    token = _token()
    pr = _req("GET", f"/repos/{REPO}/pulls/{pr_number}", token)
    if not pr["head"]["ref"].startswith("request/ns-"):
        raise ToolError("not a namespace request PR")
    runs = _req("GET", f"/repos/{REPO}/commits/{pr['head']['sha']}/check-runs", token)["check_runs"]
    checks = {c["name"]: c["conclusion"] or c["status"] for c in runs}
    if pr["merged"]:
        state = "merged"
    elif pr["state"] == "closed":
        state = "closed"
    elif any(v in ("queued", "in_progress") for v in checks.values()):
        state = "checks running"
    elif checks.get("merge-gate") == "failure":
        state = "waiting for human approval, or blocked by policy (see the merge-gate log)"
    else:
        state = pr.get("mergeable_state") or "unknown"
    return {"state": state, "checks": checks, "url": pr["html_url"]}


# ---------- server: strict tools ----------

def _strict(fn) -> Tool:
    """Build the tool, then forbid unknown arguments.

    The SDK's argument model ignores extra keys. A typo or an injected field must fail loudly,
    so the model is replaced by a subclass with extra="forbid" and the advertised schema is
    rebuilt from it (it then says additionalProperties: false).
    """
    tool = Tool.from_function(fn)
    base = tool.fn_metadata.arg_model
    strict = type(base.__name__, (base,), {"model_config": ConfigDict(extra="forbid"), "__module__": base.__module__})
    tool.fn_metadata.arg_model = strict
    tool.parameters = strict.model_json_schema(by_alias=True)
    return tool


mcp = MCPServer("sleepwalker-platform", tools=[_strict(f) for f in (list_clusters, request_namespace, request_status)])


if __name__ == "__main__":
    mcp.run()
