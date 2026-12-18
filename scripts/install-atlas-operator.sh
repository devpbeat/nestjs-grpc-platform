#!/usr/bin/env bash
# Installs the pinned Atlas operator, which applies database migrations. Safe to run again.
set -euo pipefail
cd "$(dirname "$0")/.."

helm upgrade --install atlas-operator oci://ghcr.io/ariga/charts/atlas-operator --version 0.10.0 \
  --kube-context "kind-${KIND_CLUSTER_NAME:-paved-road}" --namespace atlas-operator --create-namespace \
  --values platform/atlas-operator/values.yaml --wait --timeout 5m >/dev/null
echo "The Atlas operator is ready"
