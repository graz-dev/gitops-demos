#!/usr/bin/env bash
# Revert a failed release in Git (git revert, so the history keeps it) and wait
# until the Application is Healthy again: revert.sh pricing|checkout
set -euo pipefail
source "$(dirname "$0")/common.sh"
app=${1:-pricing}
file=$(app_file "$app")

dir=$(git_checkout)
# A release that still has to come out of Git: random errors in the manifest,
# or a new version the rollout aborted (the checkout rollback after promotion).
if ! grep -q PODINFO_RANDOM_ERROR "$dir/$file" &&
   ! { [[ "$(phase "$app")" == Degraded ]] && grep -q "${PODINFO_IMAGE}:${PODINFO_NEW}" "$dir/$file"; }; then
  die "Git has no failed $app release to revert"
fi
sha=$(git -C "$dir" log -1 --format=%H --grep="^$app: release" -- "$file")
[[ -n "$sha" ]] || die "could not find the failed $app release"
log "reverting $(git -C "$dir" log -1 --format='%h %s' "$sha")"
git -C "$dir" revert --no-edit "$sha" >/dev/null
git -C "$dir" push -q origin HEAD
k -n argocd annotate applications.argoproj.io "$app" argocd.argoproj.io/refresh=normal --overwrite >/dev/null
wait_synced "$app" "$(git -C "$dir" rev-parse HEAD)"
wait_phase "$app" Healthy 300 || die "$app did not become Healthy"
wait_until 60 "Argo CD to report Healthy" bash -c \
  "[[ \$(kubectl --context ${KCTX} -n argocd get applications.argoproj.io $app -o jsonpath='{.status.health.status}') == Healthy ]]" || true
log "Git: $(git -C "$dir" log -1 --format='%h %s')"
log "Argo CD: $(app_state "$app")"
