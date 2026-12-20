#!/usr/bin/env bash
# Builds a service, loads it into kind and deploys it with the shared chart to ENVIRONMENT.
# Usage: deploy-service.sh <name> <folder>
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/environment.sh

name="$1"
folder="$2"
cluster="${KIND_CLUSTER_NAME:-paved-road}"

tag="$(./scripts/build-image.sh "$name" "$folder")"

values=(--values "$folder/deploy/values.yaml")
if [ -f "$folder/deploy/values-$environment.yaml" ]; then
  values+=(--values "$folder/deploy/values-$environment.yaml")
fi
helm upgrade --install "$name" platform/charts/service \
  --kube-context "kind-$cluster" --namespace "$environment" \
  "${values[@]}" --set "image.tag=$tag" --wait --timeout 3m >/dev/null
echo "Deployed $name:$tag to $environment"
