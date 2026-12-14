#!/usr/bin/env bash
# Solution 2: values inline in the Application manifest.
#   demo-2.sh app-of-apps   one parent Application deploys three children
#   demo-2.sh appset        one ApplicationSet generates the same three
set -euo pipefail
source "$(dirname "$0")/common.sh"
mode=${1:-app-of-apps}
clean_solutions
case "$mode" in
  app-of-apps)
    log "applying apps/solution-2-inline/parent.yaml"
    k apply -f "$DEMO_DIR/repo/apps/solution-2-inline/parent.yaml"
    wait_apps solution-2 4 ;;   # parent + three children
  appset)
    log "applying apps/solution-2-appset/applicationset.yaml"
    k apply -f "$DEMO_DIR/repo/apps/solution-2-appset/applicationset.yaml"
    wait_apps solution-2-appset ;;
  *) die "usage: demo-2.sh app-of-apps|appset" ;;
esac
