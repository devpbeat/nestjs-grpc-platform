#!/usr/bin/env bash
# Removes Argo CD and checks that nothing restarts and that local deploys work again.
# Run `make argocd` first, and again afterwards if you want to keep it.
set -euo pipefail
cd "$(dirname "$0")/.."

kubectl=(kubectl --context "kind-${KIND_CLUSTER_NAME:-paved-road}")
fail() { echo "FAIL $1" >&2; exit 1; }
"${kubectl[@]}" get namespace argocd >/dev/null 2>&1 || fail "Argo CD is not installed"

# Pods that were already shutting down do not count.
pods() {
  for namespace in dev temporal monitoring atlas-operator; do
    "${kubectl[@]}" -n "$namespace" get pods -l app.kubernetes.io/name!=atlas-dev-db -o json |
      jq -r '.items[] | select(.metadata.deletionTimestamp == null) | "\(.metadata.namespace)/\(.metadata.name)"'
  done | sort
}
before="$(pods)"
./scripts/remove-argocd.sh
replaced="$(comm -23 <(echo "$before") <(pods))"
[ -z "$replaced" ] || fail "removing Argo CD replaced Pods: $replaced"
echo "ok   everything keeps running"

left="$("${kubectl[@]}" get deployments,statefulsets,services,configmaps,serviceaccounts,roles,clusterroles,jobs -A -o json --show-managed-fields |
  jq -r '.items[] | select(any(.metadata.managedFields[]?; .manager == "argocd-controller")
      or any(.metadata.finalizers[]?; startswith("argocd.argoproj.io/"))) | .metadata.name')"
[ -z "$left" ] || fail "Argo CD still owns: $left"
echo "ok   Argo CD owns nothing any more"

# Both change the image, which Argo CD had set. Helm used to refuse that.
for name in router worker; do
  make --no-print-directory "$name" >/dev/null 2>&1 || fail "make $name does not work after removing Argo CD"
  echo "ok   make $name works again"
done
