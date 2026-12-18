#!/usr/bin/env bash
# Builds the Go router service, loads it into kind and deploys it to ENVIRONMENT (dev by default).
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/environment.sh

image="paved-road/router:dev"
docker build --quiet --tag "$image" services/router-go
kind load docker-image "$image" --name "${KIND_CLUSTER_NAME:-paved-road}"

"${kubectl[@]}" apply -k "services/router-go/k8s/overlays/$environment"
# The tag never changes, so restart the Pods to pick up the new image.
"${kubectl[@]}" rollout restart deployment/router
"${kubectl[@]}" rollout status deployment/router --timeout=180s
