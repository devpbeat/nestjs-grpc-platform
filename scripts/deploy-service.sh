#!/usr/bin/env bash
# Builds a service, loads it into kind and deploys it with the shared chart to ENVIRONMENT.
# Usage: deploy-service.sh <name> <folder>
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/environment.sh
source scripts/argocd.sh

name="$1"
folder="$2"
cluster="${KIND_CLUSTER_NAME:-paved-road}"

tag="$(./scripts/build-image.sh "$name" "$folder")"

values=(--values "$folder/deploy/values.yaml")
if [ -f "$folder/deploy/values-$environment.yaml" ]; then
  values+=(--values "$folder/deploy/values-$environment.yaml")
fi
# Helm refuses to change what Argo CD deployed, unless told to take it over.
takeover=()
if pause_sync "$name"; then takeover=(--take-ownership --force-conflicts); fi
helm upgrade --install "$name" platform/charts/service \
  --kube-context "kind-$cluster" --namespace "$environment" \
  "${values[@]}" --set "image.tag=$tag" ${takeover[@]+"${takeover[@]}"} --wait --timeout 3m >/dev/null
echo "Deployed $name:$tag to $environment"
