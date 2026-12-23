#!/usr/bin/env bash
# Revert the faulty pricing release in Git (git revert, so the history keeps it)
# and wait until the Application is Healthy again.
set -euo pipefail
source "$(dirname "$0")/common.sh"

dir=$(git_checkout)
grep -q PODINFO_RANDOM_ERROR "$dir/canary/pricing.yaml" || die "Git has no faulty pricing release to revert"
sha=$(git -C "$dir" log -1 --format=%H --grep='with random errors' -- canary/pricing.yaml)
[[ -n "$sha" ]] || die "could not find the faulty commit"
log "reverting $(git -C "$dir" log -1 --format='%h %s' "$sha")"
git -C "$dir" revert --no-edit "$sha" >/dev/null
git -C "$dir" push -q origin HEAD
k -n argocd annotate applications.argoproj.io pricing argocd.argoproj.io/refresh=normal --overwrite >/dev/null
wait_synced pricing "$(git -C "$dir" rev-parse HEAD)"
wait_phase pricing Healthy 300 || die "pricing did not become Healthy"
wait_until 60 "Argo CD to report Healthy" bash -c \
  "[[ \$(kubectl --context ${KCTX} -n argocd get applications.argoproj.io pricing -o jsonpath='{.status.health.status}') == Healthy ]]" || true
log "Git: $(git -C "$dir" log -1 --format='%h %s')"
log "Argo CD: $(app_state pricing)"
