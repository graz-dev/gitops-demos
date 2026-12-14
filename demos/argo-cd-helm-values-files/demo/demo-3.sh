#!/usr/bin/env bash
# Solution 3: the umbrella chart. Three Applications, one values file each.
set -euo pipefail
source "$(dirname "$0")/common.sh"
clean_solutions
log "applying apps/solution-3-umbrella"
k apply -f "$DEMO_DIR/repo/apps/solution-3-umbrella/"
wait_apps solution-3
