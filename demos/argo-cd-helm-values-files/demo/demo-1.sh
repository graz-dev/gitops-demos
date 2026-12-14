#!/usr/bin/env bash
# Solution 1: multi-source Applications (chart from the chart repository, values from Git).
set -euo pipefail
source "$(dirname "$0")/common.sh"
clean_solutions
log "applying apps/solution-1-multi-source"
k apply -f "$DEMO_DIR/repo/apps/solution-1-multi-source/"
wait_apps solution-1
