# sleepwalker

The tests ran from 10.12. to 18.12.2026. Part 2 of the article is being written.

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

## Part 1

[What does it cost to let an AI agent sleep?](https://itnext.io/what-does-it-cost-to-let-an-ai-agent-sleep-f50117d156c1) (Part 1, ITNEXT)


## License

Apache 2.0, see [LICENSE](LICENSE).
