#!/usr/bin/env bash
# Installs Temporal and its database in the temporal namespace.
set -euo pipefail
cd "$(dirname "$0")/.."

chart_version="1.10.0"
context="kind-${KIND_CLUSTER_NAME:-paved-road}"
kubectl=(kubectl --context "$context" --namespace temporal)

./scripts/install-postgres-operator.sh
"${kubectl[@]}" apply -f platform/temporal/postgres.yaml
"${kubectl[@]}" wait --for=condition=Ready cluster/temporal-postgres --timeout=300s

helm upgrade --install temporal temporal \
  --repo https://go.temporal.io/helm-charts --version "$chart_version" \
  --kube-context "$context" --namespace temporal \
  --values platform/temporal/values.yaml --wait --timeout 10m >/dev/null
echo "Temporal is ready. Open the Web UI with: make temporal-ui"
