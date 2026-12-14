# Shared helpers for this demo's scripts. Source it, don't run it.
# shellcheck shell=bash

DEMO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLUSTER=argo-cd-helm-values-files
KCTX="kind-${CLUSTER}"
WORK="${DEMO_DIR}/.work"
BIN="${DEMO_DIR}/bin"
export PATH="${BIN}:${PATH}"

# shellcheck source=../versions.env
source "${DEMO_DIR}/versions.env"
[[ -f "${DEMO_DIR}/.env" ]] && source "${DEMO_DIR}/.env"

# Host endpoints
ARGOCD_HOST=localhost:18443
KARGO_URL=https://localhost:18444
GITEA_URL=http://localhost:18300
CHARTMUSEUM_URL=http://localhost:18080

# In-cluster endpoints (the ones Argo CD and Kargo use)
GIT_REPO_IN=http://gitea-http.gitea.svc.cluster.local:3000/demos/helm-values.git
CHART_REPO_IN=http://chartmuseum.chartmuseum.svc.cluster.local:8080

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*" >&2; }
warn() { printf '\033[1;33mwarn:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

k() { kubectl --context "${KCTX}" "$@"; }

# Host-side Git URL with the admin credentials, for pushes from the laptop.
git_url_admin() { echo "http://${GITEA_ADMIN_USER}:${GITEA_ADMIN_PASSWORD}@localhost:18300/demos/${1:-helm-values}.git"; }

gitea_api() { # gitea_api METHOD PATH [JSON]
  local m=$1 p=$2 d=${3:-}
  if [[ -n "$d" ]]; then
    curl -fsS -u "${GITEA_ADMIN_USER}:${GITEA_ADMIN_PASSWORD}" -X "$m" -H 'Content-Type: application/json' -d "$d" "${GITEA_URL}/api/v1${p}"
  else
    curl -fsS -u "${GITEA_ADMIN_USER}:${GITEA_ADMIN_PASSWORD}" -X "$m" "${GITEA_URL}/api/v1${p}"
  fi
}

# wait_until TIMEOUT_SECONDS DESCRIPTION CMD...: poll CMD every 3s.
wait_until() {
  local timeout=$1 desc=$2; shift 2
  local end=$((SECONDS + timeout))
  until "$@" >/dev/null 2>&1; do
    (( SECONDS >= end )) && { warn "timed out after ${timeout}s waiting for: ${desc}"; return 1; }
    sleep 3
  done
}

# Clone the Gitea repo into a fresh work dir, check out BRANCH, print the path.
git_checkout() {
  local branch=$1 repo=${2:-helm-values}
  local dir="${WORK}/git/${repo}-${branch//\//-}"
  rm -rf "$dir"; mkdir -p "$(dirname "$dir")"
  git clone -q "$(git_url_admin "$repo")" "$dir"
  git -C "$dir" config user.name "Demo Operator"
  git -C "$dir" config user.email "operator@demo.local"
  git -C "$dir" checkout -q "$branch"
  echo "$dir"
}

# Commit everything in DIR, if anything changed, and push it.
git_commit_push() {
  local dir=$1 msg=$2
  git -C "$dir" add -A
  git -C "$dir" diff --cached --quiet && return 0
  git -C "$dir" commit -q -m "$msg"
  git -C "$dir" push -q origin HEAD
}

# Delete Argo CD Applications/ApplicationSets matching a label selector and
# wait until they (and, through the resources finalizer, their resources) are gone.
delete_apps() {
  local selector=$1
  k -n argocd delete applicationsets.argoproj.io -l "$selector" --ignore-not-found --wait=false >/dev/null
  k -n argocd delete applications.argoproj.io -l "$selector" --ignore-not-found --wait=false >/dev/null
  wait_until 240 "applications ${selector} deleted" \
    bash -c "[[ -z \"\$(kubectl --context ${KCTX} -n argocd get applications.argoproj.io -l '${selector}' -o name)\" ]]"
}

