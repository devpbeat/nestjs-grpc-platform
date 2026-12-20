#!/usr/bin/env bash
# Removes Argo CD and leaves everything it managed running, ready for the other make commands.
set -euo pipefail

context="kind-${KIND_CLUSTER_NAME:-paved-road}"
kubectl=(kubectl --context "$context")
# Stop it first, so that it does not undo what follows.
"${kubectl[@]}" -n argocd delete statefulset argocd-application-controller --ignore-not-found >/dev/null

# Kubernetes remembers which program set each field, and Helm refuses to change a field that another
# program set. So remove Argo CD from that record. Nothing restarts, because no setting changes.
# Objects from chart hooks also carry a finalizer that only Argo CD clears. Left behind, it would keep
# them from ever being deleted.
# This looks at every object instead of asking Argo CD, so it also repairs a half-removed installation.
"${kubectl[@]}" api-resources --verbs=list,patch --output=name | grep -v '\.argoproj\.io$' |
  while read -r kind; do
    # Some kinds cannot be read this way. Argo CD does not manage those.
    { "${kubectl[@]}" get "$kind" --all-namespaces --show-managed-fields -o json </dev/null 2>/dev/null || true; } |
      jq -c --arg kind "$kind" '.items[] | select(any(.metadata.managedFields[]?; .manager == "argocd-controller")
            or any(.metadata.finalizers[]?; startswith("argocd.argoproj.io/")))
        | {kind: $kind, name: .metadata.name, namespace: (.metadata.namespace // "default"), patch: {metadata: {
            resourceVersion: .metadata.resourceVersion,
            finalizers: [.metadata.finalizers[]? | select(startswith("argocd.argoproj.io/") | not)],
            annotations: {"argocd.argoproj.io/tracking-id": null},
            managedFields: [.metadata.managedFields[]? | select(.manager != "argocd-controller")]}}}'
  done |
  while read -r object; do
    field() { jq -r ".$1" <<<"$object"; }
    "${kubectl[@]}" -n "$(field namespace)" patch "$(field kind)" "$(field name)" --type=merge \
      -p "$(jq -c .patch <<<"$object")" </dev/null >/dev/null
  done

# The applications have no finalizer, so deleting them leaves their resources alone.
"${kubectl[@]}" -n argocd delete applications.argoproj.io --all >/dev/null 2>&1 || true
helm uninstall argocd --kube-context "$context" --namespace argocd >/dev/null 2>&1 || true
"${kubectl[@]}" delete namespace argocd --ignore-not-found >/dev/null
echo "Argo CD is removed. Everything it managed keeps running."
