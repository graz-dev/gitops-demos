# gitops-demos

Local, reproducible demos of Argo CD, Argo Rollouts and Kargo. Each demo runs on its own kind cluster, with everything it needs installed by one command.

| Demo | What it shows | Run |
|---|---|---|
| [argo-cd-helm-values-files](demos/argo-cd-helm-values-files/) | Three ways to supply your own values to a third-party Helm chart with Argo CD, and promoting chart versions with Kargo | `cd demos/argo-cd-helm-values-files && make up` |
| [argo-rollouts-blue-green-canary](demos/argo-rollouts-blue-green-canary/) | Blue-green and canary releases with Argo Rollouts, synced by Argo CD, with an automatic rollback driven by a Prometheus analysis | `cd demos/argo-rollouts-blue-green-canary && make up` |
