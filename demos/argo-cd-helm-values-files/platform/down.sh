#!/usr/bin/env bash
# Delete the demo's kind cluster. Keeps .env, bin/ and .work/ (rm them by hand for a clean start).
set -euo pipefail
source "$(dirname "$0")/../scripts/lib.sh"
if kind get clusters 2>/dev/null | grep -qx "$CLUSTER"; then
  kind delete cluster --name "$CLUSTER"
else
  echo "Cluster $CLUSTER does not exist."
fi
