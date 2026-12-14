#!/usr/bin/env bash
# Package the podinfo chart from source and manage it in ChartMuseum.
#   charts.sh build             package 6.17.0 and 7.0.0
#   charts.sh publish VERSION   upload a version
#   charts.sh delete VERSION    remove a version
set -euo pipefail
source "$(dirname "$0")/../scripts/lib.sh"

PKG="${WORK}/charts"
SRC="${WORK}/podinfo-src"

build() {
  mkdir -p "$PKG"
  [[ -d "$SRC/.git" ]] || git clone -q "$PODINFO_REPO" "$SRC"
  for tag in "$PODINFO_OLD" "$PODINFO_NEW"; do
    [[ -f "$PKG/podinfo-${tag}.tgz" ]] && continue
    log "packaging podinfo ${tag} from source"
    git -C "$SRC" checkout -q "$tag"
    helm package "$SRC/charts/podinfo" -d "$PKG" >/dev/null
  done
}

case "${1:-}" in
  build) build ;;
  publish)
    [[ -f "$PKG/podinfo-$2.tgz" ]] || build
    log "publishing podinfo $2 to ${CHARTMUSEUM_URL}"
    curl -fsS --data-binary "@${PKG}/podinfo-$2.tgz" "${CHARTMUSEUM_URL}/api/charts" >/dev/null ;;
  delete)
    curl -fsS -X DELETE "${CHARTMUSEUM_URL}/api/charts/podinfo/$2" >/dev/null 2>&1 || true ;;
  *) die "usage: charts.sh build | publish VERSION | delete VERSION" ;;
esac
