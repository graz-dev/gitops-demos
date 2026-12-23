#!/usr/bin/env bash
# Blue-green: release checkout 7.1.0 to the preview Service and stop at the
# pause, so the new version can be checked before it gets production traffic.
set -euo pipefail
source "$(dirname "$0")/common.sh"

reset_app checkout
commit_release checkout "$PODINFO_NEW" "" "checkout: release ${PODINFO_NEW}"

log "waiting for the new pods behind checkout-preview"
wait_phase checkout Paused 300 || die "checkout did not pause; check ${ROLLOUTS_URL}"
wait_until 60 "checkout-preview on ${PODINFO_NEW}" bash -c \
  "[[ \$(curl -fsS --max-time 2 ${CHECKOUT_PREVIEW_URL}/version | jq -r .version) == ${PODINFO_NEW} ]]"
wait_until 60 "Argo CD to report Suspended" bash -c \
  "[[ \$(kubectl --context ${KCTX} -n argocd get applications.argoproj.io checkout -o jsonpath='{.status.health.status}') == Suspended ]]" || true

cat <<MSG

checkout is paused, waiting for a promotion.

  checkout-active   ${CHECKOUT_ACTIVE_URL}/version   answers $(version_at "$CHECKOUT_ACTIVE_URL")
  checkout-preview  ${CHECKOUT_PREVIEW_URL}/version   answers $(version_at "$CHECKOUT_PREVIEW_URL")
  Argo CD           https://${ARGOCD_HOST}/applications/argocd/checkout   $(app_state checkout)

Promote it with:

  make promote

or with the Argo Rollouts plugin, from this folder:

  PATH="\$PWD/bin:\$PATH" kubectl argo rollouts promote checkout -n blue-green --context ${KCTX}

MSG
