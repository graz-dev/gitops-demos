#!/usr/bin/env bash
# Automated blue-green: release a good checkout 7.1.0. Smoke tests run against
# checkout-preview, Argo Rollouts promotes on its own, and a post-promotion
# analysis checks production traffic before the old version scales down.
set -euo pipefail
export CHECKOUT_MANIFEST=blue-green-auto/checkout.yaml
source "$(dirname "$0")/common.sh"

reset_app checkout
require_checkout_load
log "this release has no manual step: smoke tests, promotion and a 6-minute production check"
commit_release checkout "$PODINFO_NEW" "" "checkout: release ${PODINFO_NEW} with automated promotion"
watch_bluegreen || die "the release was aborted: $(bg_summary "$(bg_run post)")"

cat <<MSG

checkout ${PODINFO_NEW} is live, with no manual promotion.

  Smoke tests        $(bg_summary "$(bg_run pre)")
  Production check   $(bg_summary "$(bg_run post)")
  checkout-active    ${CHECKOUT_ACTIVE_URL}/version answers $(version_at "$CHECKOUT_ACTIVE_URL")
  Argo CD            $(app_state checkout)

MSG
