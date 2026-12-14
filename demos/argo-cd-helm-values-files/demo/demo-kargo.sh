#!/usr/bin/env bash
# Kargo pipeline dev -> staging -> prod for the podinfo chart.
#   demo-kargo.sh render           render manifests to stage/<stage> branches (default)
#   demo-kargo.sh update-version   write targetRevision into each Application manifest
# Ends with podinfo 7.0.0 on dev and staging, and 6.17.0 on prod.
set -euo pipefail
source "$(dirname "$0")/common.sh"
source "$(dirname "$0")/kargo-lib.sh"
variant=${1:-render}
P=helm-values
KD="$DEMO_DIR/repo/kargo"
[[ "$variant" == render || "$variant" == update-version ]] || die "unknown variant: $variant"

clean_solutions

log "Kargo: Project, Warehouse and the '$variant' Stages"
k apply -f "$KD/project.yaml" >/dev/null
k -n "$P" delete promotiontask.kargo.akuity.io --all --ignore-not-found >/dev/null
k apply -f "$KD/warehouse.yaml"
for f in "$KD/$variant"/*.yaml; do k apply -f "$f"; done

log "Argo CD: the Applications Kargo will drive"
if [[ "$variant" == render ]]; then
  k apply -f "$DEMO_DIR/repo/apps/kargo-render/"
else
  k apply -f "$DEMO_DIR/repo/apps/solution-2-inline/parent.yaml"
fi

log "waiting for Freight podinfo ${PODINFO_OLD} to reach dev and staging (auto-promotion)"
kargo refresh warehouse --project "$P" podinfo >/dev/null 2>&1 || true
wait_until 180 "Freight ${PODINFO_OLD}" bash -c "source '$DEMO_DIR/demo/kargo-lib.sh'; source '$DEMO_DIR/scripts/lib.sh'; [[ -n \$(freight_for $P $PODINFO_OLD) ]]"
old=$(freight_for "$P" "$PODINFO_OLD")
if [[ -z "$(freight_for "$P" "$PODINFO_NEW")" ]]; then
  ensure_stage "$P" dev "$PODINFO_OLD"
  ensure_stage "$P" staging "$PODINFO_OLD"
  if [[ "$(stage_version "$P" prod)" != "$PODINFO_OLD" ]]; then
    log "promoting ${PODINFO_OLD} to prod (manual, like a person in the UI)"
    read -r ph name < <(promote "$P" prod "$old"); [[ "$ph" == Succeeded ]] || die "promotion to prod: $ph $name"
  fi
  log "publishing podinfo ${PODINFO_NEW}: the Warehouse turns it into new Freight"
  "$DEMO_DIR/platform/charts.sh" publish "$PODINFO_NEW"
  kargo refresh warehouse --project "$P" podinfo >/dev/null 2>&1 || true
else
  # Rerun: make sure prod holds the old version.
  if [[ "$(stage_version "$P" prod)" != "$PODINFO_OLD" ]]; then
    read -r ph name < <(promote "$P" prod "$old"); [[ "$ph" == Succeeded ]] || die "promotion to prod: $ph $name"
  fi
fi

ensure_stage "$P" dev "$PODINFO_NEW" 180
ensure_stage "$P" staging "$PODINFO_NEW" 180
for s in dev staging prod; do printf '  %-8s podinfo %s\n' "$s" "$(stage_version "$P" "$s")"; done
log "open ${KARGO_URL}/project/${P} to see the pipeline"
