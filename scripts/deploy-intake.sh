#!/usr/bin/env bash
# Builds the intake service, loads it into kind and deploys it to ENVIRONMENT (dev by default).
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/environment.sh

image="paved-road/intake:dev"
docker build --quiet --tag "$image" --build-context proto=proto services/intake-nest
kind load docker-image "$image" --name "${KIND_CLUSTER_NAME:-paved-road}"

"${kubectl[@]}" apply -k "services/intake-nest/k8s/overlays/$environment"
# The tag never changes, so restart the Pods to pick up the new image.
"${kubectl[@]}" rollout restart deployment/intake
"${kubectl[@]}" rollout status deployment/intake --timeout=180s
