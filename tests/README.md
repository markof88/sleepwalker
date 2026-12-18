# Tests for Part 2

These are the scripts behind every test in Part 2 of the article, and the result files the
article's tables and charts come from. They ran on GKE in europe-west3 between 10.12. and
18.12.2026.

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
| `p4` | CPU limit, morning rush, full workers (P4, P6) | A small CPU limit is a slow wake, The morning rush, When the workers are full | `setup.sh`, `rush.sh`, `p6b.sh` |
| `p7` | Drain and node loss | Drain and node loss | `prepare.sh`, `drain.sh`, `loss.sh` |
| `p3` | agent-sandbox against Substrate on the same nodes | Same nodes, same agent | `bucket.sh`, `gate.sh`, `day.sh`, `sub-day.sh` |
| `p5` | kagent with Claude | A real agent with Claude | `runset.sh` |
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
