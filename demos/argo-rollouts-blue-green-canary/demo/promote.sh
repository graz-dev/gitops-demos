#!/usr/bin/env bash
# Promote a paused rollout: promote.sh checkout|pricing
set -euo pipefail
source "$(dirname "$0")/common.sh"
app=${1:-checkout}
ns=$(app_ns "$app")

[[ "$(phase "$app")" == Paused ]] || die "$app is not paused (phase: $(phase "$app")). Nothing to promote."
old_rs=$(k -n "$ns" get rollout "$app" -o jsonpath='{.status.stableRS}')
log "promoting $app"
rollouts promote "$app" -n "$ns" >/dev/null
promoted_at=$SECONDS

# For pricing, the promotion only skips the current pause; demo-canary follows the rest.
[[ "$app" == checkout ]] || exit 0

wait_until 120 "checkout-active on ${PODINFO_NEW}" bash -c \
  "[[ \$(curl -fsS --max-time 2 ${CHECKOUT_ACTIVE_URL}/version | jq -r .version) == ${PODINFO_NEW} ]]" \
  || die "checkout-active does not answer with ${PODINFO_NEW}"
wait_phase checkout Healthy 120 || die "checkout did not become Healthy"
log "checkout-active and checkout-preview now answer $(version_at "$CHECKOUT_ACTIVE_URL") and $(version_at "$CHECKOUT_PREVIEW_URL")"
log "the old ReplicaSet (checkout-${old_rs}) stays up for a while, then scales down"
wait_until 120 "the old ReplicaSet to scale down" bash -c \
  "[[ \$(kubectl --context ${KCTX} -n blue-green get rs checkout-${old_rs} -o jsonpath='{.status.replicas}') == 0 ]]" \
  || die "checkout-${old_rs} did not scale down"
log "checkout-${old_rs} scaled down $((SECONDS - promoted_at)) seconds after the promotion"
wait_until 60 "Argo CD to report Healthy" bash -c \
  "[[ \$(kubectl --context ${KCTX} -n argocd get applications.argoproj.io checkout -o jsonpath='{.status.health.status}') == Healthy ]]" || true
log "Argo CD: $(app_state checkout)"
