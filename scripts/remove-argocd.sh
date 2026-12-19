#!/usr/bin/env bash
# Removes Argo CD and leaves everything it managed running, ready for the other make commands.
set -euo pipefail

context="kind-${KIND_CLUSTER_NAME:-paved-road}"
kubectl=(kubectl --context "$context")
"${kubectl[@]}" get namespace argocd >/dev/null 2>&1 || { echo "Argo CD is not installed"; exit 0; }

# Stop it first, so that it does not undo what follows.
"${kubectl[@]}" -n argocd delete statefulset argocd-application-controller --ignore-not-found >/dev/null

# Kubernetes remembers which program set each field, and Helm refuses to change a field that another
# program set. So remove Argo CD from that record. Nothing restarts, because no setting changes.
"${kubectl[@]}" -n argocd get applications -o json |
  jq -r '[.items[] | select(.metadata.name != "root") | .status.resources[]?
    | "\(.kind)\(if .group then "." + .version + "." + .group else "" end) \(.namespace // "default") \(.name)"]
    | unique[]' |
  while read -r kind namespace name; do
    object="$("${kubectl[@]}" -n "$namespace" get "$kind" "$name" --ignore-not-found --show-managed-fields -o json </dev/null)"
    [ -n "$object" ] || continue
    patch="$(jq -c '{metadata: {
      annotations: {"argocd.argoproj.io/tracking-id": null},
      managedFields: [.metadata.managedFields[] | select(.manager != "argocd-controller")]}}' <<<"$object")"
    "${kubectl[@]}" -n "$namespace" patch "$kind" "$name" --type=merge -p "$patch" </dev/null >/dev/null
  done

# The applications have no finalizer, so deleting them leaves their resources alone.
"${kubectl[@]}" -n argocd delete applications --all >/dev/null
helm uninstall argocd --kube-context "$context" --namespace argocd >/dev/null 2>&1 || true
"${kubectl[@]}" delete namespace argocd >/dev/null
echo "Argo CD is removed. Everything it managed keeps running."
