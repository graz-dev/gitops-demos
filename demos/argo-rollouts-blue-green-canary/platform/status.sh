#!/usr/bin/env bash
# Print URLs, where the credentials are, and the state of the components and apps.
set -euo pipefail
source "$(dirname "$0")/../scripts/lib.sh"

if ! kind get clusters 2>/dev/null | grep -qx "$CLUSTER"; then
  echo "Cluster $CLUSTER does not exist. Run: make up"; exit 0
fi

health() { # health NAMESPACE
  local ns=$1 total ready
  total=$(k -n "$ns" get deploy -o name 2>/dev/null | wc -l | tr -d ' ')
  ready=$(k -n "$ns" get deploy -o json 2>/dev/null | jq '[.items[] | select((.status.readyReplicas // 0) == .spec.replicas)] | length')
  printf '%s/%s deployments ready' "$ready" "$total"
}
app() { # app NAME: Argo CD sync and health, plus the version the URL answers with
  printf '%s, %s' "$(k -n argocd get applications.argoproj.io "$1" -o jsonpath='{.status.sync.status}/{.status.health.status}' 2>/dev/null || echo missing)" \
    "$(curl -fsS --max-time 2 "$2/version" 2>/dev/null | jq -r '.version // "no answer"' 2>/dev/null || echo 'no answer')"
}

printf '\nCluster:  %s (kubectl context %s)\n\n' "$CLUSTER" "$KCTX"
printf '%-18s %-34s %s\n' \
  "Argo CD"          "https://${ARGOCD_HOST}"  "user admin, $(health argocd)" \
  "Argo Rollouts"    "${ROLLOUTS_URL}"         "$(health argo-rollouts)" \
  "Gitea"            "${GITEA_URL}"            "user ${GITEA_ADMIN_USER:-?}, $(health gitea)" \
  "Prometheus"       "${PROMETHEUS_URL}"       "$(health monitoring)" \
  "checkout-active"  "${CHECKOUT_ACTIVE_URL}"  "$(app checkout "$CHECKOUT_ACTIVE_URL")" \
  "checkout-preview" "${CHECKOUT_PREVIEW_URL}" "$(app checkout "$CHECKOUT_PREVIEW_URL")" \
  "pricing"          "${PRICING_URL}"          "$(app pricing "$PRICING_URL")"
printf '\nPasswords: %s\n' "${DEMO_DIR}/.env"
printf 'Git repo:  %s/demos/argo-rollouts\n\n' "$GITEA_URL"
