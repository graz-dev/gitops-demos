#!/usr/bin/env bash
# Automated blue-green where the problem shows up only in production: a good
# checkout 7.1.0 passes the smoke tests and is promoted, then its pods start
# failing. The post-promotion analysis aborts the release and checkout-active
# goes back to 7.0.0, which is still running.
set -euo pipefail
export CHECKOUT_MANIFEST=blue-green-auto/checkout.yaml
source "$(dirname "$0")/common.sh"

# Called by watch_bluegreen as soon as checkout-active switches to the new pods.
# podinfo answers 500 on its API once fault injection is on. This changes the
# running pods, not Git: it stands in for a bug that only production traffic finds.
inject_faults() {
  local hash load ip
  hash=$(k -n blue-green get rollout checkout -o jsonpath='{.status.blueGreen.activeSelector}')
  load=$(k -n blue-green get pod -l app=checkout-load -o name | head -1)
  log "simulating a problem that only production traffic reveals: fault injection on the new pods"
  for ip in $(k -n blue-green get pods -l "rollouts-pod-template-hash=$hash" -o jsonpath='{.items[*].status.podIP}'); do
    k -n blue-green exec "$load" -- curl -fsS -o /dev/null -X POST "http://$ip:9898/fault_injection/enable"
  done
}

reset_app checkout
require_checkout_load
log "this release passes the smoke tests and fails in production, after the promotion"
commit_release checkout "$PODINFO_NEW" "" "checkout: release ${PODINFO_NEW} with automated promotion"
ON_SWITCH=inject_faults
if watch_bluegreen; then die "the release was not rolled back"; fi
wait_until 60 "checkout-active back on ${PODINFO_OLD}" bash -c \
  "[[ \$(source '$DEMO_DIR/demo/common.sh'; svc_version active) == ${PODINFO_OLD} ]]" || true
[[ -n "$BACK_AT" ]] || BACK_AT=$SECONDS
wait_until 60 "Argo CD to report Degraded" bash -c \
  "[[ \$(kubectl --context ${KCTX} -n argocd get applications.argoproj.io checkout -o jsonpath='{.status.health.status}') == Degraded ]]" || true

dir=$(git_checkout)
cat <<MSG

The release was rolled back after the promotion.

  Timeline       switch to ${PODINFO_NEW} at $((SWITCH_AT - WATCH_START))s, abort $((ABORT_AT - SWITCH_AT))s later, traffic back on ${PODINFO_OLD} $((BACK_AT - SWITCH_AT))s after the switch
  Production     $(bg_summary "$(bg_run post)")
  checkout-active now points to $(svc_version active)
  Argo CD        $(app_state checkout)
  Git            still has $(git -C "$dir" log -1 --format='%h %s' -- blue-green/checkout.yaml)

The faults were injected into the running pods, not committed: Git has a
version that passed its smoke tests. Revert it with:

  make revert APP=checkout

MSG
