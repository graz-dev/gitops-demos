# Blue-green and canary releases with Argo Rollouts

Two apps, released through Git, synced by Argo CD and rolled out by Argo Rollouts:

- `checkout` uses **blue-green**: the new version starts next to the old one, behind a preview Service, and gets production traffic only when you promote it.
- `pricing` uses **canary**: the new version takes over one step at a time, while a Prometheus analysis checks its success rate. A faulty release is aborted on its own.

It goes with the Akuity blog post [Automating Blue-Green and Canary Deployments with Argo Rollouts](https://akuity.io/blog/automating-blue-green-and-canary-deployments-with-argo-rollouts). Both apps run [podinfo](https://github.com/stefanprodan/podinfo), released from 7.0.0 to 7.1.0.

Everything runs on your laptop: a kind cluster with Argo CD, Argo Rollouts, Prometheus, and a Gitea server for the Git repository.

Tested on macOS 26.7 (Apple M5) with Docker 29.5 through Colima, kind v0.33.0 (Kubernetes v1.37.0), Argo CD v3.6.7 and Argo Rollouts v1.11.0. All versions are in [versions.env](versions.env).

## Requirements

- Docker. The cluster uses about 2 GB of memory and half a CPU. With Colima, the default VM is too small: start it with `colima start --cpu 4 --memory 8` or more. The demo was tested on a 6-CPU, 14 GB VM.
- `brew install kind kubectl helm yq jq`

## Run it

```bash
make up                    # cluster, Argo CD, Argo Rollouts, Prometheus, Gitea (about 4 minutes)
make demo-blue-green       # release checkout 7.1.0 to the preview Service
make promote               # send production traffic to it
make demo-blue-green-auto  # release checkout 7.1.0 with smoke tests and automated promotion
make demo-canary           # release pricing 7.1.0 step by step (a bit over 15 minutes)
make demo-canary-rollback  # release a faulty pricing 7.1.0 and watch it abort
make revert                # take the faulty pricing release out of Git
make down                  # delete everything
```

Each `demo-*` step resets its app to 7.0.0 first, so you can run them in any order and more than once. Two more blue-green steps show what happens when a release fails: `make demo-blue-green-auto-smoke-fail` and `make demo-blue-green-auto-rollback`, followed by `make revert APP=checkout`. `make help` lists every command.

| What | URL | Login |
|---|---|---|
| Argo CD | https://localhost:19443 | `admin`, password in `.env` |
| Argo Rollouts dashboard | http://localhost:19310/rollouts | |
| Gitea | http://localhost:19300/demos/argo-rollouts | `gitea-admin`, password in `.env` |
| Prometheus | http://localhost:19090 | |
| `checkout-active` | http://localhost:19081/version | |
| `checkout-preview` | http://localhost:19082/version | |
| `pricing` | http://localhost:19083/version | |

Argo CD uses a self-signed certificate, so the browser shows a warning the first time.

`make up` also downloads the `argocd` CLI and the `kubectl-argo-rollouts` plugin into `./bin`. To use the plugin from your shell, run `export PATH="$PWD/bin:$PATH"` in this folder; then `kubectl argo rollouts get rollout pricing -n canary --watch` follows a release live. The `argocd` session lasts 24 hours; `make login` starts a new one.

## What to look at

**Blue-green** (`make demo-blue-green`). The script commits `checkout` 7.1.0 to Git, and Argo Rollouts starts four new pods behind `checkout-preview`. Then it stops: `checkout-preview` answers 7.1.0, `checkout-active` still answers 7.0.0, and the Application shows `Suspended` in Argo CD. Promote with `make promote` or with the plugin, as the script prints. Both Services then answer 7.1.0, and the old pods stay up for about 30 seconds before they scale down, in case you need to switch back.

**Automated blue-green** (`make demo-blue-green-auto`). The script commits `blue-green-auto/checkout.yaml` as `blue-green/checkout.yaml`, so the same `checkout` Rollout gets three additions. Before the promotion, a Kubernetes Job sends 20 requests to `checkout-preview` and fails on the first error. If it passes, Argo Rollouts promotes the new version on its own. After the switch, a post-promotion analysis checks the success rate of the new pods on production traffic, five times, one minute apart. The old pods stay up during this check, so a failure can send traffic straight back to them, and scale down about 30 seconds after it passes. The release takes about 7 minutes, and Argo CD shows `Progressing` until the check passes.

- `make demo-blue-green-auto-smoke-fail` commits 7.1.0 with `PODINFO_RANDOM_ERROR=true`. The smoke-test Job fails within seconds, the release is aborted, and `checkout-active` keeps answering 7.0.0 the whole time.
- `make demo-blue-green-auto-rollback` commits a good 7.1.0. It passes the smoke tests and is promoted. Then the script turns on podinfo's fault injection in the new pods, so they answer 500 to every request. This changes the running pods, not Git: it simulates a problem that only production traffic reveals. About 4 minutes after the switch, the third failed measurement aborts the release and `checkout-active` goes back to 7.0.0.

In both cases the Application shows `Degraded` and Git still has the release. `make revert APP=checkout` reverts that commit.

**Canary** (`make demo-canary`). The script commits `pricing` 7.1.0. With 5 replicas, each step moves one more share of the pods: 1 of 5, then 2, then 4, each followed by a 5-minute pause, then all 5. There is no traffic router: the `pricing` Service spreads requests across all pods, so the canary gets its share by pod count. A load generator (`canary/load.yaml`) sends steady traffic, and the AnalysisRun checks the success rate of the new pods every minute. `make promote APP=pricing` skips the current pause.

**Rollback** (`make demo-canary-rollback`). The script commits 7.1.0 with `PODINFO_RANDOM_ERROR=true`, which makes podinfo fail some requests. The success rate of the new pod drops below 95%, and the third failed measurement aborts the release, about 4 minutes after the canary pod starts. All pods go back to 7.0.0 and the Application shows `Degraded`. Git still asks for the faulty version: Argo Rollouts fixed the cluster, not the repository. `make revert` reverts that commit, and the Application is `Healthy` again.

## Repository layout

`make up` pushes `repo/` to Gitea as `demos/argo-rollouts`:

```
apps/                         the two Argo CD Applications
blue-green/checkout.yaml      Rollout, checkout-active and checkout-preview Services
blue-green/load.yaml          load generator for checkout-active
blue-green-auto/checkout.yaml the same Rollout with smoke tests, automated promotion and a production check
canary/pricing.yaml           Rollout, AnalysisTemplate and pricing Service
canary/load.yaml              load generator for pricing
```

`platform/` installs the cluster and `demo/` holds the `make` steps. Every release is a commit to Gitea. The only change the scripts make to the cluster directly is the fault injection in `make demo-blue-green-auto-rollback`.

`make up` pushes `repo/` only when the Gitea repository is empty. To start from scratch, run `make down && make up`.

## Notes

- The analyses need traffic: with no requests, the success-rate query has no value and the analysis fails even a good release. The two load generators run all the time for this reason.
- Prometheus scrapes every pod with a container port named `http-metrics` and labels the series with the pod name. The query selects the new pods by the hash Argo Rollouts puts in their name.
- Argo CD checks Gitea every minute. The scripts ask Argo CD to refresh after each commit, so releases start right away.
- Host ports 19081 to 19083, 19090, 19300, 19310 and 19443 must be free. They don't clash with the other demo in this repository.
