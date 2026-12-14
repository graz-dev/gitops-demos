#!/usr/bin/env bash
# Print URLs, where the credentials are, and component health.
set -euo pipefail
source "$(dirname "$0")/../scripts/lib.sh"

if ! kind get clusters 2>/dev/null | grep -qx "$CLUSTER"; then
  echo "Cluster $CLUSTER does not exist. Run: make up"; exit 0
fi

health() { # health NAMESPACE
  local ns=$1 total ready
  total=$(k -n "$ns" get deploy -o name 2>/dev/null | wc -l | tr -d ' ')
  ready=$(k -n "$ns" get deploy -o jsonpath='{range .items[*]}{.status.readyReplicas}/{.spec.replicas}{"\n"}{end}' 2>/dev/null | awk -F/ '$1==$2' | wc -l | tr -d ' ')
  printf '%s/%s deployments ready' "$ready" "$total"
}

charts=$(curl -fsS "${CHARTMUSEUM_URL}/api/charts/podinfo" 2>/dev/null | jq -r '[.[].version] | join(", ")' || echo unavailable)

printf '\nCluster:      %s (kubectl context %s)\n\n' "$CLUSTER" "$KCTX"
printf '%-13s %-28s %-20s %s\n' \
  "Argo CD"      "https://${ARGOCD_HOST}"     "user admin"                          "$(health argocd)" \
  "Kargo"        "${KARGO_URL}"               "user admin"                          "$(health kargo)" \
  "Gitea"        "${GITEA_URL}"               "user ${GITEA_ADMIN_USER:-?}"         "$(health gitea)" \
  "ChartMuseum"  "${CHARTMUSEUM_URL}"         ""                                    "$(health chartmuseum)" \
  "cert-manager" ""                           ""                                    "$(health cert-manager)"
printf '\nPasswords:    %s\n' "${DEMO_DIR}/.env"
printf 'Git repo:     %s/demos/helm-values\n' "$GITEA_URL"
printf 'podinfo:      %s in ChartMuseum\n\n' "$charts"
