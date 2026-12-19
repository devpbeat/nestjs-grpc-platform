#!/usr/bin/env bash
# Builds a service, loads it into kind and deploys it with the shared chart to ENVIRONMENT.
# Usage: deploy-service.sh <name> <folder>
# Extra docker build arguments come from <folder>/deploy/build-args, one per line.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/environment.sh

name="$1"
folder="$2"
shift 2
cluster="${KIND_CLUSTER_NAME:-paved-road}"

if [ -f "$folder/deploy/build-args" ]; then
  while IFS= read -r argument || [ -n "$argument" ]; do
    if [ -n "$argument" ]; then set -- "$@" "$argument"; fi
  done <"$folder/deploy/build-args"
fi

# The tag comes from the content of the image. The same code keeps the same tag, so nothing restarts.
# Provenance is off because it records the build time, which would give every build a new ID.
image_id="$(docker build --quiet --provenance=false "$@" "$folder")"
tag="${image_id#sha256:}"
tag="${tag:0:12}"
docker tag "$image_id" "paved-road/$name:$tag"
kind load docker-image "paved-road/$name:$tag" --name "$cluster"

values=(--values "$folder/deploy/values.yaml")
if [ -f "$folder/deploy/values-$environment.yaml" ]; then
  values+=(--values "$folder/deploy/values-$environment.yaml")
fi
helm upgrade --install "$name" platform/charts/service \
  --kube-context "kind-$cluster" --namespace "$environment" \
  "${values[@]}" --set "image.tag=$tag" --wait --timeout 3m >/dev/null
echo "Deployed $name:$tag to $environment"
