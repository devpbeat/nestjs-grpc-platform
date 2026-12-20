#!/usr/bin/env bash
# Installs Prometheus, Grafana and Jaeger, then loads the dashboards and alerts from Git.
set -euo pipefail
cd "$(dirname "$0")/.."

chart_version="96.8.2"
context="kind-${KIND_CLUSTER_NAME:-paved-road}"
kubectl=(kubectl --context "$context" --namespace monitoring)

kubectl --context "$context" apply -f platform/kind/namespaces.yaml >/dev/null
if ! "${kubectl[@]}" get secret grafana-admin >/dev/null 2>&1; then
  "${kubectl[@]}" create secret generic grafana-admin \
    --from-literal=admin-user=admin --from-literal=admin-password="$(openssl rand -hex 24)"
fi
helm upgrade --install monitoring kube-prometheus-stack \
  --repo https://prometheus-community.github.io/helm-charts --version "$chart_version" \
  --kube-context "$context" --namespace monitoring \
  --values platform/monitoring/values.yaml --wait --timeout 10m >/dev/null
"${kubectl[@]}" apply -k platform/monitoring
"${kubectl[@]}" rollout status deployment/jaeger --timeout=180s >/dev/null
echo "Monitoring is ready. Open Grafana with: make grafana"
