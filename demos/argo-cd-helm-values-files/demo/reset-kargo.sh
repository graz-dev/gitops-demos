#!/usr/bin/env bash
# Put the Kargo part back to its starting point, so `make demo-kargo` can run
# again: removes Stages, Freight and Promotions, the stage/* branches, the Kargo
# Applications, and unpublishes podinfo 7.0.0. Keeps the Project and its credentials.
set -euo pipefail
source "$(dirname "$0")/common.sh"
P=helm-values
log "removing Kargo Stages, Warehouse, Freight and Promotions"
k -n "$P" delete stages.kargo.akuity.io,warehouses.kargo.akuity.io,promotiontasks.kargo.akuity.io --all --ignore-not-found >/dev/null
k -n "$P" delete promotions.kargo.akuity.io,freight.kargo.akuity.io --all --ignore-not-found >/dev/null
delete_apps 'demo'
log "deleting stage/* branches"
for b in $(git ls-remote --heads "$(git_url_admin)" 'stage/*' | awk '{print $2}' | sed 's|refs/heads/||'); do
  git push -q "$(git_url_admin)" --delete "$b"
done
log "restoring apps/solution-2-inline on main (the update-version variant edits it)"
dir=$(git_checkout main)
cp "$DEMO_DIR"/repo/apps/solution-2-inline/children/*.yaml "$dir/apps/solution-2-inline/children/"
git_commit_push "$dir" "Reset chart versions for the Kargo demo" >/dev/null
log "unpublishing podinfo ${PODINFO_NEW}"
"$DEMO_DIR/platform/charts.sh" delete "$PODINFO_NEW"
