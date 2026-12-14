# Helm values files with Argo CD

You deploy a Helm chart someone else maintains, and you keep your own values for it in Git, one set per environment. This demo shows three ways to wire that up in Argo CD, using the podinfo chart and three environments (`dev`, `staging`, `prod`), and then how Kargo moves a new chart version from one environment to the next.

Everything runs on your laptop: Argo CD, Kargo, a Gitea server for the Git repository and a ChartMuseum for the chart.

Tested on macOS (Apple Silicon) with Argo CD v3.6.4 and Kargo v1.12.8. All versions are in [versions.env](versions.env).

## Requirements

- Docker. With Colima: `colima start --cpu 6 --memory 12`
- `brew install kind kubectl helm yq jq`

## Run it

```bash
make up          # cluster, Argo CD, Kargo, Gitea, ChartMuseum (about 5 minutes)
make demo-1      # Solution 1: multiple sources
make demo-2      # Solution 2: inline values with App of Apps
make demo-3      # Solution 3: umbrella chart
make demo-kargo  # Promoting chart versions with Kargo
make down        # delete everything
```

Each step removes the Applications of the previous one, so Argo CD only shows the solution you are looking at. `make help` lists every command.

| What | URL | Login |
|---|---|---|
| Argo CD | https://localhost:18443 | `admin`, password in `.env` |
| Kargo | https://localhost:18444 | `admin`, password in `.env` |
| Gitea | http://localhost:18300/demos/helm-values | `gitea-admin`, password in `.env` |
| ChartMuseum | http://localhost:18080/index.yaml | |

Argo CD and Kargo use self-signed certificates, so the browser shows a warning the first time.

`make up` also downloads the `argocd` and `kargo` CLIs into `./bin` and logs them in: try `./bin/argocd app list` or `./bin/kargo get stages --project helm-values`. Sessions last 24 hours; `make login` starts new ones.

## What to look at

**Solution 1, multiple sources** (`make demo-1`). Open `podinfo-prod` in Argo CD: the chart comes from ChartMuseum and the values from `multiple-source-application/values-prod.yaml` in Gitea, through `ref: values`. The values files stay plain podinfo values, and each Application pins its own chart version. The Applications are in `apps/solution-1-multi-source/`.

**Solution 2, inline values** (`make demo-2`). The parent Application `podinfo-apps` deploys the three Applications in `apps/solution-2-inline/children/`, each with its values in `helm.valuesObject` and its own `targetRevision`. `make demo-2-appset` generates the same three from one ApplicationSet (`apps/solution-2-appset/`).

**Solution 3, umbrella chart** (`make demo-3`). `helm-umbrella-chart/Chart.yaml` declares podinfo as a dependency, and each `values-<env>.yaml` sets its values under the `podinfo:` key. The chart version lives in `Chart.yaml`, so it is shared: once podinfo 7.0.0 is in ChartMuseum (`make demo-kargo` publishes it), change the dependency version in Gitea and all three Applications move to it together.

**Kargo** (`make demo-kargo`). A Warehouse watches ChartMuseum. podinfo 6.17.0 goes through dev, staging and prod; then the demo publishes 7.0.0, which moves to dev and staging on its own. Prod waits for you: promote it from the Kargo UI.

The Stages in `kargo/render/stages.yaml` render the umbrella chart for each Stage into the branch `stage/<stage>`, and the Applications in `apps/kargo-render/` deploy those branches. To see what a chart upgrade really changes, promote 7.0.0 to prod and open the latest commit on `stage/prod` in Gitea.

`make demo-kargo VARIANT=update-version` runs the lighter option instead: `yaml-update` writes the new chart version into each Stage's Application in `apps/solution-2-inline/children/`. Run `make reset-kargo` before switching variants, or to start the Kargo part over.

## Repository layout

`make up` pushes `repo/` to Gitea as `demos/helm-values`:

```
helm-umbrella-chart/           Solution 3: Chart.yaml and values-<env>.yaml
multiple-source-application/   Solution 1: values-<env>.yaml
apps/                          the Argo CD Applications for each solution
kargo/                         Project, Warehouse and Stages
```

`platform/` installs the cluster and `demo/` holds the `make` steps.

`make up` pushes `repo/` only when the Gitea repository is empty, so your edits in Gitea survive a rerun. To start from scratch, run `make down && make up`.

## Notes

- Gitea and ChartMuseum use plain HTTP inside the cluster to keep the setup small. Kargo only sends credentials over HTTP with `controller.allowCredentialsOverHTTP: true` ([platform/kargo-values.yaml](platform/kargo-values.yaml)). Use HTTPS anywhere else.
- ChartMuseum serves a classic Helm repository (`index.yaml`). An OCI registry works too: use `oci://` URLs in the Applications and in `Chart.yaml`.
- Host ports 18080, 18300, 18443 and 18444 must be free.
