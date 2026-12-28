# sleepwalker

The tests ran from 10.12. to 24.12.2026. Part 2 of the article is out: [One million sleeping agents, six nodes, 0.42 seconds to wake one](https://medium.com/itnext/one-million-sleeping-agents-six-nodes-0-42-seconds-to-wake-one-eda87bee369a).

AI agents that sleep most of the time, on a platform you can rebuild from git.

## What this is

A real platform on Google Kubernetes Engine, built only from this repo:

- OpenTofu for the foundation: project, network, management cluster
- Argo CD for GitOps
- Crossplane v2 to create the workload clusters and team namespaces
- Sveltos to put add-ons on each workload cluster
- Agent Substrate and agent-sandbox to run agents that sleep and wake
- `tests/`: the scripts and results of every test in Part 2

The clusters are deleted between test days and built again from git.

## The story

You ask Claude Code: "give me a namespace for team payments". Claude calls a narrow MCP
tool (`tools/intent-mcp`). The tool writes one `TeamNamespace` file from a fixed template
and opens a pull request as a GitHub App that can only write contents and pull requests.
Policy checks the pull request and decides if it may merge without a human. Argo CD,
Crossplane and Sveltos then create the namespace on the workload cluster.

Then the same platform runs 10k, 100k and 1M sleeping agents, and we measure what it costs.

## Rules for this repo

- No secrets in git. Crossplane and Sveltos log in to Google Cloud with Workload Identity,
  so the management cluster holds no keys. The two keys the tests need (the GitHub App key
  and an Anthropic API key) stay in local files and are passed in at run time.
- Every push is scanned with gitleaks.
- Every number in the article comes from a run in `tests/`. The scripts and the result files are there.
  Only the large per-agent files are left out.

## The articles

- [What does it cost to let an AI agent sleep?](https://itnext.io/what-does-it-cost-to-let-an-ai-agent-sleep-f50117d156c1) (Part 1, ITNEXT)
- [One million sleeping agents, six nodes, 0.42 seconds to wake one](https://medium.com/itnext/one-million-sleeping-agents-six-nodes-0-42-seconds-to-wake-one-eda87bee369a) (Part 2, ITNEXT)


## More traps from Part 2

These did not fit in the article. Each one cost me time.

1. Crossplane late initialization copied about 30 Google defaults into the cluster spec, and the next update tried to change the default node pool, which no longer existed. Moving those fields to `initProvider` and setting the management policies fixed it. The upstream issue from 2024 was closed as stale, never fixed.
2. Crossplane's watch circuit breaker opened on every cluster create and made the composite resource report Ready late. In the v2.5.0 source the breaker counts the composite's own status writes. I reproduced crossplane#7062: one spec change, 58 rewrites in 100 seconds. The fix, PR #8080, was still open on 18.12.2026.
3. On GitHub, a failed merge-gate check from the `pull_request` event keeps blocking a pull request after a human approves it. A new run from the approval event does not clear it. A small workflow that re-runs the failed job on approval does.

Two checks passed. Anonymous access to the API server is set to `LIMITED`: from inside the cluster without a token, `/api` and `/version` answer 401 and only the health endpoints answer 200. And a README change I pushed myself merged without review. That was not a hole: I am the code owner. The same change from the bot was blocked and asked for a code owner review.

## License

Apache 2.0, see [LICENSE](LICENSE).
