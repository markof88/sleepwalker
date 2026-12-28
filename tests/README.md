# Tests for Part 2

These are the scripts behind every test in Part 2 of the article, and the result files the
article's tables and charts come from. They ran on GKE in europe-west3 between 10.12. and
24.12.2026.

They are lab scripts. Each one ran on my setup and did its job, but they are not a finished
tool. Read a script before you run it, and expect to change paths and sizes for your cluster.

## Before you run anything

1. Build the platform from this repo (see `infra/` and `platform/`).
2. Copy `settings.example.env` to `settings.env` and fill in your values. Git ignores `settings.env`.
3. Every script sources `tests/settings.env` first. It uses its own gcloud and kubectl config,
   so a test never runs against a cluster you did not mean.
4. The tests create real Google Cloud resources. Delete the clusters when you are done.

## The tests

| Folder | Test | Article section | Start with |
|---|---|---|---|
| `p1` | Wake an agent on another node | Waking up on another node | `run.sh`, `batch.sh` |
| `p8` | Can team A reach team B? | Can team A reach team B? | the YAML files, applied by hand |
| `p4` | Morning rush, full workers, first CPU limit run (P4, P6) | The morning rush on six nodes, When the workers are full, A small CPU limit is a slow wake | `setup.sh`, `rush.sh`, `p6b.sh` |
| `p7` | Drain and node loss | Drain and node loss | `prepare.sh`, `drain.sh`, `loss.sh` |
| `p3` | First head-to-head, 14.12.2026 (not used, see below) | Mistakes I made | `bucket.sh`, `gate.sh`, `day.sh`, `sub-day.sh` |
| `p3r` | Fair head-to-head, CPU limit and worker layout, 18.12. and 21.12.2026 | Same node type, same agent, A small CPU limit is a slow wake, The morning rush on six nodes | `sandbox-day.sh`, `substrate-day.sh` |
| `p5` | kagent: first runs 15.12., burst rerun 24.12.2026 | A real agent with Claude | `runset.sh`, `burst-rerun.sh` |
| `p2` | 10,000, 100,000 and 1,000,000 asleep | The ladder | `install.sh`, `setup.sh`, `day.sh`, `r1m.sh`, `tests.sh` |
| `p2m` | Bigger agents (50, 200, 500 MB) | Bigger agents | `sweep.sh` |
| `p2driver` | Go load driver used by `p2` and `p2m` | The ladder | see its README |
| `microvm` | microVM worker pool and template | used by P4 and P7 | |

P5 needs an Anthropic API key. It is read from your environment by `kagent install`, never from a file in this repo.

## Results

`results/` holds the CSV, text and summary files behind the article's numbers. File names end
with the date of the run. Most CSVs have one line per agent and phase:
`phase,name,start_unix,end_unix,seconds,attempts,rc,error`.

Left out because of size: the per-agent create and prep files of the 10k, 100k and 1M runs
(about 200 MB), raw component logs, and install outputs.

The first head-to-head on 14.12.2026 (`p3-*-20261214`, `p4-p3g-*-20261214`) is kept for the
record, but the article does not use it. Its Substrate side woke mostly from the node's local
snapshot copy and agent-sandbox from Cloud Storage, so it was not fair. The fair rerun is in
`p3-r-*-20261218` (agent-sandbox) and `p2-r-*-20261221` (Substrate, CPU limit, worker layout),
with the logs in `p3r-*`. The kagent burst rerun is in `p5-rr-*-20261224` and `p5r-burst-log-20261224.txt`.
