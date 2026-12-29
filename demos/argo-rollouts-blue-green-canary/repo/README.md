# argo-rollouts

Two apps released with Argo Rollouts, synced by Argo CD.

- `blue-green/checkout.yaml`: blue-green release with a preview Service and a manual promotion
- `blue-green/load.yaml`: steady production traffic for `checkout-active`
- `blue-green-auto/checkout.yaml`: the same release with smoke tests, automated promotion and a production check. The demo commits it as `blue-green/checkout.yaml`, the folder Argo CD syncs.
- `canary/pricing.yaml`: canary release in three steps, checked by a Prometheus analysis
- `canary/load.yaml`: steady traffic for `pricing`, so the analysis has data
- `apps/`: the two Argo CD Applications
