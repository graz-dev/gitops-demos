# Helpers shared by the demo scripts. Source it.
# shellcheck shell=bash
source "$(dirname "${BASH_SOURCE[0]}")/../scripts/lib.sh"

# Where each app lives: namespace and manifest path in the Git repository.
app_ns()   { case $1 in checkout) echo blue-green ;; pricing) echo canary ;; *) die "unknown app: $1" ;; esac; }
app_file() { case $1 in checkout) echo blue-green/checkout.yaml ;; pricing) echo canary/pricing.yaml ;; esac; }
# The source in ./repo. checkout has a manual and an automated blue-green
# manifest; both are committed as blue-green/checkout.yaml, the folder Argo CD syncs.
CHECKOUT_MANIFEST=${CHECKOUT_MANIFEST:-blue-green/checkout.yaml}
app_src()  { case $1 in checkout) echo "$CHECKOUT_MANIFEST" ;; pricing) echo canary/pricing.yaml ;; esac; }

phase()     { k -n "$(app_ns "$1")" get rollout "$1" -o jsonpath='{.status.phase}' 2>/dev/null; }
app_state() { k -n argocd get applications.argoproj.io "$1" -o jsonpath='{.status.sync.status}/{.status.health.status}' 2>/dev/null; }
version_at() { curl -fsS --max-time 2 "$1/version" 2>/dev/null | jq -r '.version' 2>/dev/null || true; }

# The app's manifest as committed to Git: the baseline from ./repo with the
# image tag set to VERSION and, for the faulty release, random errors enabled.
render_manifest() { # render_manifest APP VERSION [faulty]
  local src
  src="$DEMO_DIR/repo/$(app_src "$1")"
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
  # A ReplicaSet of an earlier release that is still scaled up would make the
  # next release a fast rollback, and Argo Rollouts would skip its analyses.
  wait_until 180 "old $app ReplicaSets to scale down" bash -c "[[ \$(source '$DEMO_DIR/demo/common.sh'; extra_pods $app) == 0 ]]" \
    || die "old $app ReplicaSets did not scale down"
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

# Pods of APP outside its stable ReplicaSet.
extra_pods() { # extra_pods APP
  local ns stable
  ns=$(app_ns "$1"); stable=$(k -n "$ns" get rollout "$1" -o jsonpath='{.status.stableRS}')
  k -n "$ns" get rs -l "app=$1" -o json |
    jq --arg s "$stable" '[.items[] | select(.metadata.labels["rollouts-pod-template-hash"] != $s) | .status.replicas // 0] | add // 0'
}

# --- Automated blue-green (checkout) -------------------------------------------

# The version behind a checkout Service, read from the ReplicaSet its selector
# points to. With faults injected, /version answers 500, so HTTP can't tell.
svc_version() { # svc_version active|preview
  local hash
  hash=$(k -n blue-green get rollout checkout -o jsonpath="{.status.blueGreen.$1Selector}")
  [[ -n "$hash" ]] || { echo none; return; }
  k -n blue-green get rs "checkout-$hash" -o jsonpath='{.spec.template.spec.containers[0].image}' | sed 's/.*://'
}

# Production traffic must reach every active checkout pod before the release:
# the post-promotion analysis reads it.
require_checkout_load() {
  k -n blue-green rollout status deploy/checkout-load --timeout=120s >/dev/null || die "the checkout-load generator is not running"
  wait_until 150 "requests to reach every active checkout pod" bash -c \
    "[[ \$(curl -fsS --data-urlencode 'query=count(rate(http_requests_total{namespace=\"blue-green\"}[1m]) > 10)' ${PROMETHEUS_URL}/api/v1/query | jq -r '.data.result[0].value[1] // 0') -ge 4 ]]" \
    || die "Prometheus does not see at least 10 requests per second on each checkout pod; check ${PROMETHEUS_URL}"
}

bg_run() { k -n blue-green get rollout checkout -o jsonpath="{.status.blueGreen.$1PromotionAnalysisRunStatus.name}"; }
bg_summary() { # bg_summary RUN
  k -n blue-green get analysisrun "$1" -o json | jq -r '.status as $s | ($s.metricResults[0] // {}) as $m |
    "\($s.phase // "Pending"): \($m.count // 0) measurements, \($m.successful // 0) successful, \($m.failed // 0) failed, last value \($m.measurements[-1].value // "none")"'
}

# Follow an automated checkout release and print each event once: smoke tests,
# the switch of checkout-active, the post-promotion measurements, the scale-down
# of the old ReplicaSet and the Argo CD health. Calls the function named in
# ON_SWITCH right after checkout-active moves to the new version.
# Returns when the rollout is Healthy (0) or Degraded (1).
watch_bluegreen() {
  WATCH_START=$SECONDS; HTTP_SEEN=""; SWITCH_AT=""; BACK_AT=""; ABORT_AT=""
  local start=$SECONDS old_rs pre="" post="" pre_state="" post_state="" active="" health="" old_left=1 seen=""
  old_rs=$(k -n blue-green get rollout checkout -o jsonpath='{.status.stableRS}')
  t() { printf '%3ds' $((SECONDS - start)); }
  while :; do
    local p a h r v
    p=$(phase checkout); a=$(svc_version active); h=$(k -n argocd get applications.argoproj.io checkout -o jsonpath='{.status.health.status}')
    [[ " $seen " == *" $a "* ]] || seen="$seen $a"
    v=$(version_at "$CHECKOUT_ACTIVE_URL"); [[ -z "$v" || " $HTTP_SEEN " == *" $v "* ]] || HTTP_SEEN="$HTTP_SEEN $v"
    [[ "$h" != "$health" ]] && { log "$(t) Argo CD health: $h"; health=$h; }
    r=$(bg_run pre); if [[ -n "$r" && "$r" != "$pre" ]]; then pre=$r; log "$(t) smoke tests started: AnalysisRun $r, checkout-active answers $(version_at "$CHECKOUT_ACTIVE_URL")"; fi
    if [[ -n "$pre" ]]; then
      r=$(k -n blue-green get analysisrun "$pre" -o jsonpath='{.status.phase}' 2>/dev/null)
      [[ "$r" != "$pre_state" && "$r" =~ Successful|Failed|Error ]] && { log "$(t) smoke tests: $r ($(job_result "$pre"))"; pre_state=$r; }
    fi
    if [[ "$a" != "$active" ]]; then
      [[ -n "$active" ]] && log "$(t) checkout-active now points to $a"
      [[ -n "$active" && "$a" == "$PODINFO_NEW" ]] && SWITCH_AT=$SECONDS
      [[ -n "$active" && "$a" == "$PODINFO_OLD" ]] && BACK_AT=$SECONDS
      [[ -n "$active" && "$a" == "$PODINFO_NEW" && -n "${ON_SWITCH:-}" ]] && "$ON_SWITCH"
      active=$a
    fi
    r=$(bg_run post); if [[ -n "$r" && "$r" != "$post" ]]; then post=$r; log "$(t) post-promotion analysis started: AnalysisRun $r"; fi
    if [[ -n "$post" ]]; then
      r=$(bg_summary "$post"); [[ "$r" != "$post_state" ]] && { log "$(t) post-promotion analysis: $r"; post_state=$r; }
    fi
    if [[ $old_left == 1 && "$(k -n blue-green get rs "checkout-$old_rs" -o jsonpath='{.status.replicas}')" == 0 ]]; then
      log "$(t) the old ReplicaSet checkout-$old_rs scaled down"; old_left=0
    fi
    if [[ "$p" == Healthy && "$(k -n blue-green get rollout checkout -o jsonpath='{.status.stableRS}')" != "$old_rs" ]]; then
      [[ $old_left == 0 ]] && break
    fi
    [[ "$p" == Degraded ]] && { WATCH_SEEN=$seen; ABORT_AT=${ABORT_AT:-$SECONDS}; return 1; }
    sleep 2
  done
  WATCH_SEEN=$seen
  return 0
}

# Result of the smoke-test Job started by an AnalysisRun: its status and exit code.
job_result() { # job_result RUN
  local uid job
  uid=$(k -n blue-green get analysisrun "$1" -o jsonpath='{.metadata.uid}' 2>/dev/null)
  job=$(k -n blue-green get job -l "analysisrun.argoproj.io/uid=$uid" -o name 2>/dev/null | head -1)
  [[ -n "$job" ]] || { echo "no Job found"; return; }
  k -n blue-green get pods -l "job-name=${job#job.batch/}" -o json |
    jq -r '"Job \(.items[0].metadata.labels["job-name"]), exit code \(.items[0].status.containerStatuses[0].state.terminated.exitCode // "unknown")"'
}
