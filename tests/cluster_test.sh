#!/usr/bin/env bash
# Runs `make up` twice and `make down` against a throwaway cluster.
set -euo pipefail
cd "$(dirname "$0")/.."

cluster="paved-road-test-$$"
run_make() { make --no-print-directory "$1" KIND_CLUSTER_NAME="$cluster"; }
cleanup() { kind delete cluster --name "$cluster" >/dev/null 2>&1 || true; }
trap cleanup EXIT

run_make up
second_run="$(run_make up)"
[[ "$second_run" == *"already exists"* ]]
echo "ok   make up is safe to run twice"

kubectl --context "kind-$cluster" wait --for=condition=Ready node --all --timeout=120s >/dev/null
echo "ok   node is ready"

for namespace in dev preview; do
  kubectl --context "kind-$cluster" get namespace "$namespace" >/dev/null
  echo "ok   namespace $namespace exists"
done

run_make down
if kind get clusters 2>/dev/null | grep -qx "$cluster"; then
  echo "FAIL make down left the cluster running"
  exit 1
fi
echo "ok   make down removes the cluster"
