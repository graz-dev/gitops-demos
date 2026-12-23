#!/usr/bin/env bash
# Canary: release pricing 7.1.0 in three steps (20%, 40%, 80% of the pods),
# with a Prometheus analysis running in the background the whole time.
set -euo pipefail
source "$(dirname "$0")/common.sh"

require_load
reset_app pricing
cat <<MSG

This release takes a bit over 15 minutes: three steps, each followed by a
5-minute pause. To skip the current pause, run in another terminal:

  make promote APP=pricing

Watch it in the Argo Rollouts dashboard: ${ROLLOUTS_URL}/rollout/canary/pricing

MSG
commit_release pricing "$PODINFO_NEW" "" "pricing: release ${PODINFO_NEW}"
start=$SECONDS
stamp() { printf '%02d:%02d' $(( (SECONDS - start) / 60 )) $(( (SECONDS - start) % 60 )); }

last=-1
while :; do
  p=$(phase pricing)
  [[ "$p" == Degraded ]] && die "the release was aborted: $(analysis_summary "$(analysis_run)")"
  step=$(k -n canary get rollout pricing -o jsonpath='{.status.currentStepIndex}')
  if [[ "$p" == Healthy && "$step" == 6 ]]; then break; fi
  # Pause steps (1, 3, 5) start once the pods of the step before are in place.
  if [[ "$step" != "$last" && "$step" =~ ^[135]$ ]]; then
    log "$(stamp) $(pods_on "$PODINFO_NEW") of 5 pods run ${PODINFO_NEW}, pausing 5 minutes (step $((step + 1)) of 6)"
    last=$step
  fi
  sleep 5
done
wait_until 120 "all pricing pods on ${PODINFO_NEW}" bash -c "[[ \$(source '$DEMO_DIR/demo/common.sh'; pods_on ${PODINFO_NEW}) == 5 ]]" || true
log "$(stamp) $(pods_on "$PODINFO_NEW") of 5 pods run ${PODINFO_NEW}: the release is complete"

run=$(k -n canary get analysisrun -l "rollouts-pod-template-hash=$(k -n canary get rollout pricing -o jsonpath='{.status.stableRS}')" \
  --sort-by=.metadata.creationTimestamp -o name | tail -1 | cut -d/ -f2)
log "analysis $run: $(analysis_summary "$run")"
log "Argo CD: $(app_state pricing)"
