# Kargo helpers. Source it after scripts/lib.sh.
# shellcheck shell=bash

# Name of the Freight carrying podinfo VERSION in PROJECT.
freight_for() { # freight_for PROJECT VERSION
  k -n "$1" get freight.kargo.akuity.io -o json 2>/dev/null |
    jq -r --arg v "$2" '[.items[] | select(any(.charts[]?; .version==$v))][0].metadata.name // empty'
}

# podinfo version currently in STAGE of PROJECT.
stage_version() { # stage_version PROJECT STAGE
  k -n "$1" get freight.kargo.akuity.io -o json 2>/dev/null |
    jq -r --arg s "$2" '[.items[] | select(.status.currentlyIn[$s] != null)][0].charts[0].version // empty'
}

# Promote FREIGHT to STAGE and wait for the Promotion to finish. Prints "PHASE NAME".
promote() { # promote PROJECT STAGE FREIGHT
  local p=$1 s=$2 f=$3 name
  # Freight becomes available downstream only once the upstream Stage verifies
  # it, a few seconds after it lands there: retry while Kargo says it is not.
  local i out
  for i in $(seq 1 40); do
    if out=$(kargo promote --project "$p" --stage "$s" --freight "$f" -o jsonpath='{.metadata.name}' 2>&1); then name=$out; break; fi
    grep -q "is not available to Stage" <<<"$out" || { echo "Error $out"; return 0; }
    sleep 3
  done
  [[ -n "${name:-}" ]] || { echo "Error $out"; return 0; }
  wait_until 420 "promotion $name" bash -c \
    "kubectl --context ${KCTX} -n $p get promotion.kargo.akuity.io $name -o jsonpath='{.status.phase}' | grep -qE 'Succeeded|Failed|Errored|Aborted'" || true
  echo "$(k -n "$p" get promotion.kargo.akuity.io "$name" -o jsonpath='{.status.phase}') $name"
}

wait_stage_version() { # wait_stage_version PROJECT STAGE VERSION [TIMEOUT]
  wait_until "${4:-300}" "$2 on podinfo $3" bash -c \
    "source '$DEMO_DIR/scripts/lib.sh'; source '$DEMO_DIR/demo/kargo-lib.sh'; [[ \$(stage_version $1 $2) == '$3' ]]"
}

# Wait for auto-promotion to bring VERSION to STAGE; if it hasn't happened
# after WAIT seconds, promote by hand.
ensure_stage() { # ensure_stage PROJECT STAGE VERSION [WAIT]
  local p=$1 s=$2 v=$3
  wait_stage_version "$p" "$s" "$v" "${4:-120}" && return 0
  log "auto-promotion of $v to $s did not happen; promoting by hand"
  promote "$p" "$s" "$(freight_for "$p" "$v")"
  wait_stage_version "$p" "$s" "$v" 300
}
