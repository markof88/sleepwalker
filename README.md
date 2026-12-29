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

## Rebuild it yourself

This builds the whole platform in your own Google Cloud project: the network, the management cluster, Argo CD, Crossplane, Sveltos and one workload cluster with its add-ons. On 10.12.2026 my rebuild took 22 minutes and 7 seconds, from the start of the foundation layer until the first workload cluster was Ready. The bootstrap layer in step 2 runs once per project and is not in that time.

Everything here creates real resources, and you pay for them. Do the teardown at the end when you are done.

### What you need

A Google Cloud project with billing turned on, and an account that is Owner of it. Then the tools, here with Homebrew on macOS. The code asks for OpenTofu `~> 1.13.0`, so check that `tofu version` shows 1.13, not 1.14:

```bash
brew install opentofu
tofu version
brew install --cask gcloud-cli
gcloud components install kubectl gke-gcloud-auth-plugin
gke-gcloud-auth-plugin --version
```

Without the auth plugin on your PATH, every kubectl call fails with "connection refused", and that is easy to misread.

Log in and pick your project. OpenTofu uses the Application Default Credentials from the second line:

```bash
gcloud auth login
gcloud auth application-default login
gcloud config set project YOUR_PROJECT_ID
```

Argo CD pulls the platform from git, so you need your own fork:

```bash
gh repo fork markof88/sleepwalker --clone
cd sleepwalker
```

### 1. Point the repo to your project and your fork

The project ID and the repo URL are written into the files, so Argo CD and Crossplane need no extra settings. Replace both in your fork:

```bash
git grep -l agent-stack-lab-qhkld -- ':!tests' | xargs perl -pi -e 's/agent-stack-lab-qhkld/YOUR_PROJECT_ID/g'
git grep -l markof88/sleepwalker -- ':!tests' | xargs perl -pi -e 's#markof88/sleepwalker#YOUR_USER/sleepwalker#g'
git commit -am "infra: use my project and fork" && git push
```

This changes the OpenTofu defaults and state bucket names in `infra/`, the Argo CD Applications in `platform/apps/`, the Workload Identity annotations for Crossplane and Sveltos, and the project in the cluster composition. The region is `europe-west3`. To use another one, change `region` and `mgmt_zones` in `infra/foundation/variables.tf`, `region` in the two other layers and `zone` in your cluster file.

### 2. Bootstrap: once per project

```bash
cd infra/bootstrap
tofu init
tofu apply
```

This creates the bucket for the state of the other layers and the custom role `sveltosAddonManager`: `container.admin` without cluster create, update and delete. Its state stays local. Keep the file. This layer is never destroyed, because Google Cloud blocks a deleted role ID for 7 to 37 days, and the next rebuild would fail.

### 3. Foundation

```bash
cd ../foundation
tofu init
tofu apply
$(tofu output -raw mgmt_get_credentials)
```

34 resources, about 6 minutes: the APIs, the network, the management cluster (regional, three `e2-standard-2` nodes) and the Google service accounts for Crossplane and Sveltos. Their Kubernetes service accounts are bound to them with Workload Identity, so no key is created anywhere. The last line logs you in to the management cluster through its DNS endpoint.

### 4. Argo CD

```bash
cd ../argocd-bootstrap
tofu init
tofu apply
kubectl -n argocd get applications
```

This installs Argo CD and one root Application. From here on, Argo CD manages itself and everything in `platform/apps/` from git: Crossplane and its GCP providers, the `WorkloadCluster` and `TeamNamespace` APIs, Sveltos and the add-on profiles. OpenTofu ignores later changes to both releases. In my run all Applications were Synced and Healthy about 4 minutes later.

### 5. Ask for a workload cluster

Put one file in `platform/clusters/`, for example `platform/clusters/agents-sandbox.yaml`:

```yaml
apiVersion: platform.sleepwalker.dev/v1alpha1
kind: WorkloadCluster
metadata:
  name: agents-sandbox
  namespace: clusters
spec:
  zone: europe-west3-a
  environment: dev
  machineType: e2-standard-4
  nodeCount: 1
  network:
    nodes: 10.20.0.0/24
    pods: 10.21.0.0/17
    services: 10.22.0.0/22
  labels:
    runtime: agent-sandbox
```

Commit and push. Argo CD checks git about every 3 minutes, then hands the file to Crossplane, and Crossplane creates the GKE cluster, its subnet and node pool. The same composition writes a `SveltosCluster` that logs in with Workload Identity, and Sveltos installs cert-manager, Kyverno and the team role on every cluster with the label `type: workload`. The label `runtime: agent-sandbox` also gets you agent-sandbox. Give every cluster its own network ranges.

```bash
kubectl -n clusters get workloadclusters
kubectl get sveltosclusters -A
```

In my run the cluster was Ready about 10 minutes after Argo CD, and the add-ons 2 minutes after that. The worker pools for the agent tests are in the cluster files of the tests, see the git history of `platform/clusters/`. Substrate and the tests start in `tests/README.md`.

### 6. Reach the workload cluster

```bash
gcloud container clusters get-credentials agents-sandbox --location europe-west3-a --dns-endpoint
kubectl get nodes
```

The kubeconfig this writes holds no key and no password. On every call, the auth plugin gets a short-lived token from your gcloud login. Google IAM decides who gets in, and Kubernetes RBAC decides what they may do. A copied kubeconfig opens nothing without a valid Google login. Changes still go through git: Argo CD, Crossplane and Sveltos apply them.

Teams get access to their namespace through Google groups. For a group to match, the cluster needs Google Groups for RBAC: a group named `gke-security-groups@yourdomain` in Google Workspace or Cloud Identity, with the team groups as members, and this line in the cluster file:

```yaml
  rbacSecurityGroup: gke-security-groups@yourdomain
```

Team members also need an IAM role that lets them fetch the cluster, for example Kubernetes Engine Cluster Viewer.

### Teardown

Keep this order. If you destroy the foundation first, the workload clusters stay and keep costing money.

1. Delete the files in `platform/clusters/` and push. Wait until `kubectl -n clusters get workloadclusters` is empty and the cluster is gone in the console, about 10 to 13 minutes.
2. `tofu destroy` in `infra/argocd-bootstrap`, then in `infra/foundation` (about 8 minutes).
3. Look for disks that GKE left behind: `gcloud compute disks list`. PersistentVolume disks stay after the cluster is deleted.

The bootstrap layer stays: the state bucket and the custom role. The next rebuild starts at step 3.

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
