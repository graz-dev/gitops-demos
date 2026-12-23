# Helpers shared by the demo scripts. Source it.
# shellcheck shell=bash
source "$(dirname "${BASH_SOURCE[0]}")/../scripts/lib.sh"

# Where each app lives: namespace and manifest path in the Git repository.
app_ns()   { case $1 in checkout) echo blue-green ;; pricing) echo canary ;; *) die "unknown app: $1" ;; esac; }
app_file() { case $1 in checkout) echo blue-green/checkout.yaml ;; pricing) echo canary/pricing.yaml ;; esac; }

phase()     { k -n "$(app_ns "$1")" get rollout "$1" -o jsonpath='{.status.phase}' 2>/dev/null; }
app_state() { k -n argocd get applications.argoproj.io "$1" -o jsonpath='{.status.sync.status}/{.status.health.status}' 2>/dev/null; }
version_at() { curl -fsS --max-time 2 "$1/version" 2>/dev/null | jq -r '.version' 2>/dev/null || true; }

# The app's manifest as committed to Git: the baseline from ./repo with the
# image tag set to VERSION and, for the faulty release, random errors enabled.
render_manifest() { # render_manifest APP VERSION [faulty]
  local src
  src="$DEMO_DIR/repo/$(app_file "$1")"
  sed "s|image: ${PODINFO_IMAGE}:.*|image: ${PODINFO_IMAGE}:$2|" "$src" |
    if [[ "${3:-}" == faulty ]]; then
      awk '{ print }
           /command: \["\.\/podinfo"/ {
             print "          env:"
             print "            - name: PODINFO_RANDOM_ERROR"
             print "              value: \"true\""
           }'
    else
      cat
    fi
}

# Commit the app's manifest to Git and wait until Argo CD has synced that
# commit. Prints nothing if Git already had this content.
commit_release() { # commit_release APP VERSION [faulty] MESSAGE
  local app=$1 version=$2 mode=${3:-} msg=$4 dir sha
  dir=$(git_checkout)
  render_manifest "$app" "$version" "$mode" > "$dir/$(app_file "$app")"
  if git -C "$dir" diff --quiet; then return 0; fi
  log "committing to Git: $msg"
  git_commit_push "$dir" "$msg"
  sha=$(git -C "$dir" rev-parse HEAD)
  # A Gitea webhook can't do this here: Argo CD matches the repository by
  # hostname, and Gitea reports localhost while Argo CD reads the in-cluster URL.
  k -n argocd annotate applications.argoproj.io "$app" argocd.argoproj.io/refresh=normal --overwrite >/dev/null
  wait_synced "$app" "$sha"
}

wait_synced() { # wait_synced APP SHA
  wait_until 180 "Argo CD to sync $1 at ${2:0:7}" bash -c \
    "[[ \$(kubectl --context ${KCTX} -n argocd get applications.argoproj.io $1 -o jsonpath='{.status.sync.revision} {.status.sync.status}') == '$2 Synced' ]]" \
    || die "Argo CD did not sync $1 at ${2:0:7}; see https://${ARGOCD_HOST}/applications/$1"
}

wait_phase() { # wait_phase APP PHASE TIMEOUT
  wait_until "$3" "$1 to be $2" bash -c \
    "[[ \$(kubectl --context ${KCTX} -n $(app_ns "$1") get rollout $1 -o jsonpath='{.status.phase}') == '$2' ]]"
}

# Put the app back on the 7.0.0 baseline from ./repo, through Git, and wait
# until the rollout is Healthy. A release still in progress is finished with
# promote --full, so the next release starts from a clean state.
reset_app() { # reset_app APP
  local app=$1
  log "resetting $app to ${PODINFO_OLD}"
  commit_release "$app" "$PODINFO_OLD" "" "$app: reset to ${PODINFO_OLD}"
  if [[ "$(phase "$app")" != Healthy ]]; then
    sleep 5
    [[ "$(phase "$app")" == Healthy ]] || rollouts promote "$app" -n "$(app_ns "$app")" --full >/dev/null
  fi
  wait_phase "$app" Healthy 300 || die "$app did not become Healthy after the reset"
}

# How many ready pricing pods run VERSION, ignoring pods that are shutting down.
pods_on() { # pods_on VERSION
  k -n canary get pods -l app=pricing -o json |
    jq --arg img "${PODINFO_IMAGE}:$1" '[.items[] | select(.metadata.deletionTimestamp == null)
      | select(.spec.containers[0].image == $img)
      | select(any(.status.conditions[]?; .type == "Ready" and .status == "True"))] | length'
}

# The load generator must already be sending traffic: with no requests the
# success-rate query has nothing to divide, and the analysis fails a good release.
require_load() {
  k -n canary rollout status deploy/pricing-load --timeout=120s >/dev/null || die "the pricing-load generator is not running"
  wait_until 120 "requests to reach every pricing pod" bash -c \
    "[[ \$(curl -fsS --data-urlencode 'query=count(rate(http_requests_total{namespace=\"canary\"}[1m]) > 10)' ${PROMETHEUS_URL}/api/v1/query | jq -r '.data.result[0].value[1] // 0') -ge 5 ]]" \
    || die "Prometheus does not see at least 10 requests per second on each pricing pod; check ${PROMETHEUS_URL}"
}

# The background AnalysisRun of the current pricing release, and its measurements.
analysis_run() { k -n canary get rollout pricing -o jsonpath='{.status.canary.currentBackgroundAnalysisRunStatus.name}'; }
analysis_summary() { # analysis_summary RUN
  k -n canary get analysisrun "$1" -o json | jq -r '.status as $s | ($s.metricResults[0] // {}) as $m |
    "\($s.phase // "Pending"): \($m.count // 0) measurements, \($m.successful // 0) successful, \($m.failed // 0) failed, last value \($m.measurements[-1].value // "none")"'
}
