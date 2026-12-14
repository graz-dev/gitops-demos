# Helpers shared by the demo-* scripts. Source it.
# shellcheck shell=bash
source "$(dirname "${BASH_SOURCE[0]}")/../scripts/lib.sh"

# Remove whatever the previous demo step created, so the UI only shows one solution.
clean_solutions() {
  log "removing Applications from previous demo steps"
  delete_apps 'demo'
}

# Wait until every Application with label demo=$1 is Synced and Healthy.
wait_apps() {
  local sel="demo=$1" expected=${2:-3}
  log "waiting for ${expected} Applications ($sel) to be Synced and Healthy"
  wait_until 300 "apps $sel healthy" bash -c "
    n=\$(kubectl --context ${KCTX} -n argocd get applications.argoproj.io -l '$sel' -o json |
      jq '[.items[] | select(.status.sync.status==\"Synced\" and .status.health.status==\"Healthy\")] | length')
    [[ \$n -ge $expected ]]"
  k -n argocd get applications.argoproj.io -l "$sel"
}
