#!/usr/bin/env bash
# Installs Argo CD and hands it the applications in Git. It takes over what is already running, so run
# `make postgres`, `make temporal`, `make monitoring` and `make hello` first.
set -euo pipefail
cd "$(dirname "$0")/.."

chart_version="10.20.12"
context="kind-${KIND_CLUSTER_NAME:-paved-road}"
kubectl=(kubectl --context "$context")

# These hold generated passwords, so Git cannot create them.
missing=""
for secret in dev/postgres-app dev/hello temporal/temporal-postgres-app monitoring/grafana-admin; do
  "${kubectl[@]}" -n "${secret%/*}" get secret "${secret#*/}" >/dev/null 2>&1 || missing+=" $secret"
done
if [ -n "$missing" ]; then
  echo "These Secrets are missing:$missing" >&2
  echo "Run make postgres, make temporal, make monitoring and make hello first." >&2
  exit 1
fi

# A key nobody else needs, so it can be created here instead of asking for it.
./scripts/encryption-key.sh

helm upgrade --install argocd argo-cd \
  --repo https://argoproj.github.io/argo-helm --version "$chart_version" \
  --kube-context "$context" --namespace argocd --create-namespace \
  --values platform/argocd/values.yaml --wait --timeout 10m >/dev/null
"${kubectl[@]}" apply -f platform/argocd/root.yaml
echo "Argo CD follows the main branch. Open it with: make argocd-ui"
