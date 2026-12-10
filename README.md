# sleepwalker

Work in progress. The article comes when the tests are done.

AI agents that sleep most of the time, on a platform you can rebuild from git.

## What this is

A real platform on Google Kubernetes Engine, built only from this repo:

- OpenTofu for the foundation: project, network, management cluster
- Argo CD for GitOps
- Crossplane v2 to create the workload clusters and team namespaces
- Sveltos to put add-ons on each workload cluster
- Agent Substrate and agent-sandbox to run agents that sleep and wake

The clusters are deleted between test days and built again from git.

## The story

You ask Claude: "give me a namespace for team payments". A platform agent wakes up,
checks that you may ask for it, and opens a pull request. Policy checks the pull request.
Argo CD and Crossplane create the namespace. The agent answers and goes back to sleep.

Then the same platform runs 10k, 100k and 1M sleeping agents, and we measure what it costs.

## Rules for this repo

- No secrets in git. Secrets live in GCP Secret Manager and reach the cluster through
  External Secrets Operator.
- Every push is scanned with gitleaks.
- Every number in the article comes from a run you can repeat from this repo.

## Part 1

[What does it cost to let an AI agent sleep?](https://itnext.io/what-does-it-cost-to-let-an-ai-agent-sleep-f50117d156c1) (Part 1, ITNEXT)


