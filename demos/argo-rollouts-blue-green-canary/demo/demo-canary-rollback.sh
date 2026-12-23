#!/usr/bin/env bash
# Rollback: release a faulty pricing 7.1.0 (random errors on) and watch the
# analysis abort it. Leaves everything in the aborted state for a look around.
set -euo pipefail
source "$(dirname "$0")/common.sh"

require_load
reset_app pricing
log "this release fails on purpose: the analysis should abort it in about 4 minutes"
commit_release pricing "$PODINFO_NEW" faulty "pricing: release ${PODINFO_NEW} with random errors"

wait_until 120 "the first canary pod" bash -c "[[ \$(source '$DEMO_DIR/demo/common.sh'; pods_on ${PODINFO_NEW}) -ge 1 ]]" \
  || die "no pricing pod runs ${PODINFO_NEW}"
first=$SECONDS
run=$(analysis_run)
log "the first canary pod is up; analysis $run measures it from now on"

last=""
while [[ "$(phase pricing)" != Degraded ]]; do
  (( SECONDS - first > 480 )) && die "no abort after 8 minutes: $(analysis_summary "$run")"
  now=$(analysis_summary "$run")
  if [[ "$now" != "$last" ]]; then log "$(( (SECONDS - first) / 60 ))m$(( (SECONDS - first) % 60 ))s  $now"; last=$now; fi
  sleep 5
done
aborted=$(( SECONDS - first ))
step=$(k -n canary get rollout pricing -o jsonpath='{.status.currentStepIndex}')
wait_until 120 "all pricing pods back on ${PODINFO_OLD}" bash -c \
  "[[ \$(source '$DEMO_DIR/demo/common.sh'; pods_on ${PODINFO_OLD}) == 5 && \$(source '$DEMO_DIR/demo/common.sh'; pods_on ${PODINFO_NEW}) == 0 ]]" || true
wait_until 60 "Argo CD to report Degraded" bash -c \
  "[[ \$(kubectl --context ${KCTX} -n argocd get applications.argoproj.io pricing -o jsonpath='{.status.health.status}') == Degraded ]]" || true

dir=$(git_checkout)
cat <<MSG

The release was aborted $((aborted / 60))m$((aborted % 60))s after the first canary pod started (step $((step + 1)) of 6).

  Analysis   $run: $(analysis_summary "$run")
  Pods       $(pods_on "$PODINFO_OLD") of 5 run ${PODINFO_OLD}, $(pods_on "$PODINFO_NEW") run ${PODINFO_NEW}
  Argo CD    $(app_state pricing)
  Git        still has the faulty release: $(git -C "$dir" log -1 --format='%h %s' -- canary/pricing.yaml)

Argo Rollouts went back to the stable version, but Git still asks for the faulty one.
Look at the AnalysisRun and the dashboard (${ROLLOUTS_URL}/rollout/canary/pricing), then fix Git with:

  make revert

MSG
