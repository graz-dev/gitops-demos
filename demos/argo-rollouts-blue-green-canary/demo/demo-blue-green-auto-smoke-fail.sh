#!/usr/bin/env bash
# Automated blue-green with a faulty checkout 7.1.0 (random errors on). The
# smoke-test Job fails against checkout-preview, the release is aborted, and
# production traffic never moves.
set -euo pipefail
export CHECKOUT_MANIFEST=blue-green-auto/checkout.yaml
source "$(dirname "$0")/common.sh"

reset_app checkout
require_checkout_load
log "this release fails on purpose: the smoke tests should stop it before promotion"
commit_release checkout "$PODINFO_NEW" faulty "checkout: release ${PODINFO_NEW} with random errors"
if watch_bluegreen; then die "the faulty release was promoted"; fi
wait_until 60 "Argo CD to report Degraded" bash -c \
  "[[ \$(kubectl --context ${KCTX} -n argocd get applications.argoproj.io checkout -o jsonpath='{.status.health.status}') == Degraded ]]" || true

dir=$(git_checkout)
cat <<MSG

The release was aborted before promotion. checkout-active pointed to${WATCH_SEEN} and answered${HTTP_SEEN} for the whole run.

  Smoke tests   $(bg_summary "$(bg_run pre)"), $(job_result "$(bg_run pre)")
  Argo CD       $(app_state checkout)
  Git           still has the faulty release: $(git -C "$dir" log -1 --format='%h %s' -- blue-green/checkout.yaml)

Fix Git with:

  make revert APP=checkout

MSG
