#!/usr/bin/env bash
# Log the argocd CLI in to this demo. Sessions last 24 hours.
set -euo pipefail
source "$(dirname "$0")/../scripts/lib.sh"
log "logging in the argocd CLI"
wait_until 120 "Argo CD API" curl -kfsS "https://${ARGOCD_HOST}/healthz"
argocd login "$ARGOCD_HOST" --name "$CLUSTER" --username admin --password "$ARGOCD_ADMIN_PASSWORD" \
  --insecure --grpc-web >/dev/null
