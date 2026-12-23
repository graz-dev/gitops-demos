#!/usr/bin/env bash
# Create the kind cluster and install everything the demo needs. Safe to rerun.
set -euo pipefail
source "$(dirname "$0")/../scripts/lib.sh"

# --- 1. Tools ---------------------------------------------------------------
need() { command -v "$1" >/dev/null 2>&1 || die "missing '$1'. Install it with: brew install $2"; }
need docker docker
need kind kind
need kubectl kubectl
need helm helm
need yq yq
need jq jq
need git git
need curl curl
need openssl openssl
docker info >/dev/null 2>&1 || die "Docker is not reachable. Start it with: colima start --cpu 6 --memory 12"

mkdir -p "$BIN" "$WORK"
fetch_cli() { # fetch_cli NAME VERSION URL
  local name=$1 version=$2 url=$3
  # argocd needs --client to skip the server; the rollouts plugin has no such flag.
  if [[ -x "$BIN/$name" ]] && { "$BIN/$name" version --client 2>/dev/null || "$BIN/$name" version 2>/dev/null; } | grep -q "$version"; then return; fi
  log "downloading $name $version"
  curl -fsSL -o "$BIN/$name" "$url"
  chmod +x "$BIN/$name"
}
OS=$(uname -s | tr '[:upper:]' '[:lower:]'); ARCH=$(uname -m); [[ "$ARCH" == "x86_64" ]] && ARCH=amd64
fetch_cli argocd "$ARGOCD_CLI_VERSION" \
  "https://github.com/argoproj/argo-cd/releases/download/${ARGOCD_CLI_VERSION}/argocd-${OS}-${ARCH}"
fetch_cli kubectl-argo-rollouts "$ARGO_ROLLOUTS_CLI_VERSION" \
  "https://github.com/argoproj/argo-rollouts/releases/download/${ARGO_ROLLOUTS_CLI_VERSION}/kubectl-argo-rollouts-${OS}-${ARCH}"

# --- 2. Local-only credentials ---------------------------------------------
if [[ ! -f "$DEMO_DIR/.env" ]]; then
  log "generating local credentials into .env"
  rnd() { openssl rand -base64 24 | tr -d '=+/' | cut -c1-20; }
  cat > "$DEMO_DIR/.env" <<EOF
# Local-only credentials for the argo-rollouts-blue-green-canary demo. Never commit.
GITEA_ADMIN_USER=gitea-admin
GITEA_ADMIN_PASSWORD=$(rnd)
ARGOCD_ADMIN_PASSWORD=$(rnd)
EOF
  chmod 600 "$DEMO_DIR/.env"
fi
# shellcheck disable=SC1091
source "$DEMO_DIR/.env"

# --- 3. Cluster ---------------------------------------------------------------
if ! kind get clusters 2>/dev/null | grep -qx "$CLUSTER"; then
  log "creating kind cluster $CLUSTER"
  kind create cluster --config "$DEMO_DIR/platform/kind-config.yaml" --image "$KIND_NODE_IMAGE" --wait 120s
fi

# Pull the podinfo images into the node, so releases start without a download.
for tag in "$PODINFO_OLD" "$PODINFO_NEW"; do
  img="${PODINFO_IMAGE}:${tag}"
  if ! docker exec "${CLUSTER}-control-plane" crictl inspecti "$img" >/dev/null 2>&1; then
    log "pre-pulling $img into the cluster node"
    docker exec "${CLUSTER}-control-plane" crictl pull "$img" >/dev/null
  fi
done

# --- 4. Gitea -------------------------------------------------------------------
log "installing Gitea (${GITEA_IMAGE})"
sed "s|GITEA_IMAGE|${GITEA_IMAGE}|" "$DEMO_DIR/platform/gitea.yaml" | k apply -f - >/dev/null
k -n gitea rollout status deploy/gitea --timeout=300s >/dev/null
wait_until 120 "Gitea API" curl -fsS "${GITEA_URL}/api/healthz"

if ! curl -fsS -u "${GITEA_ADMIN_USER}:${GITEA_ADMIN_PASSWORD}" "${GITEA_URL}/api/v1/user" >/dev/null 2>&1; then
  k -n gitea exec deploy/gitea -- gitea admin user create --admin \
    --username "$GITEA_ADMIN_USER" --password "$GITEA_ADMIN_PASSWORD" \
    --email admin@demo.local --must-change-password=false >/dev/null
fi
gitea_api GET /orgs/demos >/dev/null 2>&1 || gitea_api POST /orgs '{"username":"demos","visibility":"public"}' >/dev/null
gitea_api GET /repos/demos/argo-rollouts >/dev/null 2>&1 || \
  gitea_api POST /orgs/demos/repos '{"name":"argo-rollouts","private":true,"default_branch":"main"}' >/dev/null

# --- 5. Prometheus ----------------------------------------------------------------
log "installing Prometheus (${PROMETHEUS_IMAGE})"
sed "s|PROMETHEUS_IMAGE|${PROMETHEUS_IMAGE}|" "$DEMO_DIR/platform/prometheus.yaml" | k apply -f - >/dev/null
k -n monitoring rollout status deploy/prometheus --timeout=180s >/dev/null

# --- 6. Argo Rollouts ---------------------------------------------------------------
log "installing Argo Rollouts ${ARGO_ROLLOUTS_VERSION} (chart ${ARGO_ROLLOUTS_CHART_VERSION})"
helm --kube-context "$KCTX" upgrade --install argo-rollouts argo-rollouts \
  --repo https://argoproj.github.io/argo-helm --version "$ARGO_ROLLOUTS_CHART_VERSION" \
  --namespace argo-rollouts --create-namespace -f "$DEMO_DIR/platform/argo-rollouts-values.yaml" \
  --wait --timeout 5m >/dev/null

# --- 7. Argo CD ------------------------------------------------------------------
log "installing Argo CD ${ARGOCD_VERSION} (chart ${ARGOCD_CHART_VERSION})"
ARGOCD_HASH=$(argocd account bcrypt --password "$ARGOCD_ADMIN_PASSWORD")
helm --kube-context "$KCTX" upgrade --install argocd argo-cd \
  --repo https://argoproj.github.io/argo-helm --version "$ARGOCD_CHART_VERSION" \
  --namespace argocd --create-namespace -f "$DEMO_DIR/platform/argocd-values.yaml" \
  --set-string "configs.secret.argocdServerAdminPassword=${ARGOCD_HASH}" \
  --wait --timeout 10m >/dev/null

# Argo CD reads repository credentials from labeled Secrets.
k apply -f - >/dev/null <<EOF
apiVersion: v1
kind: Secret
metadata:
  name: repo-argo-rollouts
  namespace: argocd
  labels: { argocd.argoproj.io/secret-type: repository }
stringData:
  type: git
  url: ${GIT_REPO_IN}
  username: ${GITEA_ADMIN_USER}
  password: ${GITEA_ADMIN_PASSWORD}
EOF

# --- 8. Git repository and Applications ---------------------------------------------
if ! git ls-remote --exit-code --heads "$(git_url_admin)" main >/dev/null 2>&1; then
  log "seeding demos/argo-rollouts from ./repo"
  seed="${WORK}/git/seed"; rm -rf "$seed"; mkdir -p "$seed"
  cp -R "$DEMO_DIR/repo/." "$seed/"
  git -C "$seed" init -q -b main
  git -C "$seed" add -A
  git -C "$seed" -c user.name="Demo Operator" -c user.email=operator@demo.local commit -q -m "Initial content for the Argo Rollouts demo"
  git -C "$seed" push -q "$(git_url_admin)" main
fi
k apply -f "$DEMO_DIR/repo/apps/" >/dev/null
log "waiting for checkout and pricing to be Synced and Healthy"
for app in checkout pricing; do
  wait_until 300 "Application $app" bash -c \
    "[[ \$(kubectl --context ${KCTX} -n argocd get applications.argoproj.io $app -o jsonpath='{.status.sync.status}/{.status.health.status}') == Synced/Healthy ]]" \
    || die "Application $app is not Synced and Healthy; see https://${ARGOCD_HOST}/applications/$app"
done

# --- 9. CLI login -------------------------------------------------------------------
"$DEMO_DIR/platform/login.sh"

"$DEMO_DIR/platform/status.sh"
