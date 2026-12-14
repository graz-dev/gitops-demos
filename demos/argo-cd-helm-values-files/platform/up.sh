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
  if [[ -x "$BIN/$name" ]] && "$BIN/$name" version --client 2>/dev/null | grep -q "${version}"; then return; fi
  log "downloading $name $version"
  curl -fsSL -o "$BIN/$name" "$url"
  chmod +x "$BIN/$name"
}
OS=$(uname -s | tr '[:upper:]' '[:lower:]'); ARCH=$(uname -m); [[ "$ARCH" == "x86_64" ]] && ARCH=amd64
fetch_cli argocd "$ARGOCD_CLI_VERSION" "https://github.com/argoproj/argo-cd/releases/download/${ARGOCD_CLI_VERSION}/argocd-${OS}-${ARCH}"
fetch_cli kargo "$KARGO_CLI_VERSION" "https://github.com/akuity/kargo/releases/download/${KARGO_CLI_VERSION}/kargo-${OS}-${ARCH}"

# --- 2. Local-only credentials ---------------------------------------------
if [[ ! -f "$DEMO_DIR/.env" ]]; then
  log "generating local credentials into .env"
  rnd() { openssl rand -base64 24 | tr -d '=+/' | cut -c1-20; }
  cat > "$DEMO_DIR/.env" <<EOF
# Local-only credentials for the argo-cd-helm-values-files demo. Never commit.
GITEA_ADMIN_USER=gitea-admin
GITEA_ADMIN_PASSWORD=$(rnd)
KARGO_BOT_USER=kargo-bot
KARGO_BOT_PASSWORD=$(rnd)
ARGOCD_ADMIN_PASSWORD=$(rnd)
KARGO_ADMIN_PASSWORD=$(rnd)
KARGO_TOKEN_SIGNING_KEY=$(rnd)$(rnd)
EOF
  chmod 600 "$DEMO_DIR/.env"
fi
source "$DEMO_DIR/.env"

# --- 3. Cluster ---------------------------------------------------------------
if ! kind get clusters 2>/dev/null | grep -qx "$CLUSTER"; then
  log "creating kind cluster $CLUSTER"
  kind create cluster --config "$DEMO_DIR/platform/kind-config.yaml" --image "$KIND_NODE_IMAGE" --wait 120s
fi
for ns in dev staging prod; do
  k create namespace "$ns" --dry-run=client -o yaml | k apply -f - >/dev/null
done

# Pull the podinfo images into the node, so the demo works offline afterwards.
for tag in "$PODINFO_OLD" "$PODINFO_NEW"; do
  img="${PODINFO_IMAGE}:${tag}"
  if ! docker exec "${CLUSTER}-control-plane" crictl inspecti "$img" >/dev/null 2>&1; then
    log "pre-pulling $img into the cluster node"
    docker exec "${CLUSTER}-control-plane" crictl pull "$img" >/dev/null
  fi
done

# --- 4. cert-manager ----------------------------------------------------------
log "installing cert-manager ${CERT_MANAGER_CHART_VERSION}"
helm --kube-context "$KCTX" upgrade --install cert-manager cert-manager \
  --repo https://charts.jetstack.io --version "$CERT_MANAGER_CHART_VERSION" \
  --namespace cert-manager --create-namespace --set crds.enabled=true --wait >/dev/null

# --- 5. Gitea -------------------------------------------------------------------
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
gitea_api GET /repos/demos/helm-values >/dev/null 2>&1 || \
  gitea_api POST /orgs/demos/repos '{"name":"helm-values","private":true,"default_branch":"main"}' >/dev/null
gitea_api GET "/users/${KARGO_BOT_USER}" >/dev/null 2>&1 || \
  gitea_api POST /admin/users "{\"username\":\"${KARGO_BOT_USER}\",\"password\":\"${KARGO_BOT_PASSWORD}\",\"email\":\"kargo-bot@demo.local\",\"must_change_password\":false}" >/dev/null
gitea_api PUT "/repos/demos/helm-values/collaborators/${KARGO_BOT_USER}" '{"permission":"write"}' >/dev/null

# --- 6. ChartMuseum ---------------------------------------------------------------
log "installing ChartMuseum (${CHARTMUSEUM_IMAGE})"
sed "s|CHARTMUSEUM_IMAGE|${CHARTMUSEUM_IMAGE}|" "$DEMO_DIR/platform/chartmuseum.yaml" | k apply -f - >/dev/null
k -n chartmuseum rollout status deploy/chartmuseum --timeout=180s >/dev/null

# --- 7. Argo CD ------------------------------------------------------------------
log "installing Argo CD ${ARGOCD_VERSION} (chart ${ARGOCD_CHART_VERSION})"
ARGOCD_HASH=$(argocd account bcrypt --password "$ARGOCD_ADMIN_PASSWORD")
helm --kube-context "$KCTX" upgrade --install argocd argo-cd \
  --repo https://argoproj.github.io/argo-helm --version "$ARGOCD_CHART_VERSION" \
  --namespace argocd --create-namespace -f "$DEMO_DIR/platform/argocd-values.yaml" \
  --set-string "configs.secret.argocdServerAdminPassword=${ARGOCD_HASH}" \
  --wait --timeout 10m >/dev/null

# Repository Secrets: Argo CD reads them declaratively from the argocd namespace.
k apply -f - >/dev/null <<EOF
apiVersion: v1
kind: Secret
metadata:
  name: repo-helm-values
  namespace: argocd
  labels: { argocd.argoproj.io/secret-type: repository }
stringData:
  type: git
  url: ${GIT_REPO_IN}
  username: ${GITEA_ADMIN_USER}
  password: ${GITEA_ADMIN_PASSWORD}
---
apiVersion: v1
kind: Secret
metadata:
  name: repo-chartmuseum
  namespace: argocd
  labels: { argocd.argoproj.io/secret-type: repository }
stringData:
  type: helm
  name: chartmuseum
  url: ${CHART_REPO_IN}
EOF

# Gitea calls Argo CD on every push, so Applications refresh right away.
if ! gitea_api GET /repos/demos/helm-values/hooks | jq -e '.[] | select(.config.url | contains("argocd-server"))' >/dev/null; then
  gitea_api POST /repos/demos/helm-values/hooks \
    '{"type":"gitea","active":true,"events":["push"],"config":{"url":"https://argocd-server.argocd.svc.cluster.local/api/webhook","content_type":"json"}}' >/dev/null
fi

# --- 8. Kargo -------------------------------------------------------------------
log "installing Kargo ${KARGO_VERSION}"
KARGO_HASH=$(argocd account bcrypt --password "$KARGO_ADMIN_PASSWORD")
helm --kube-context "$KCTX" upgrade --install kargo oci://ghcr.io/akuity/kargo-charts/kargo \
  --version "$KARGO_CHART_VERSION" --namespace kargo --create-namespace \
  -f "$DEMO_DIR/platform/kargo-values.yaml" \
  --set-string "api.adminAccount.passwordHash=${KARGO_HASH}" \
  --set-string "api.adminAccount.tokenSigningKey=${KARGO_TOKEN_SIGNING_KEY}" \
  --wait --timeout 10m >/dev/null

# --- 9. Charts -------------------------------------------------------------------
"$DEMO_DIR/platform/charts.sh" build
"$DEMO_DIR/platform/charts.sh" publish "$PODINFO_OLD"

# --- 10. Git repository content ---------------------------------------------------
if ! git ls-remote --exit-code --heads "$(git_url_admin)" main >/dev/null 2>&1; then
  log "seeding demos/helm-values from ./repo"
  seed="${WORK}/git/seed"; rm -rf "$seed"; mkdir -p "$seed"
  cp -R "$DEMO_DIR/repo/." "$seed/"
  git -C "$seed" init -q -b main
  git -C "$seed" add -A
  git -C "$seed" -c user.name="Demo Operator" -c user.email=operator@demo.local commit -q -m "Initial content for the Helm values demo"
  git -C "$seed" push -q "$(git_url_admin)" main
fi

# --- 11. Kargo Project and its Git credentials -------------------------------
k apply -f "$DEMO_DIR/repo/kargo/project.yaml" >/dev/null
wait_until 60 "Kargo project namespace" k get namespace helm-values
k apply -f - >/dev/null <<EOF
apiVersion: v1
kind: Secret
metadata:
  name: git-helm-values
  namespace: helm-values
  labels: { kargo.akuity.io/cred-type: git }
stringData:
  repoURL: ${GIT_REPO_IN}
  username: ${KARGO_BOT_USER}
  password: ${KARGO_BOT_PASSWORD}
EOF

# --- 12. CLI logins ------------------------------------------------------------
"$DEMO_DIR/platform/login.sh"

"$DEMO_DIR/platform/status.sh"
