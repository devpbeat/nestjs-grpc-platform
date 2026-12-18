#!/usr/bin/env bash
# Builds the hello image, loads it into kind and deploys it to ENVIRONMENT (dev by default).
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/environment.sh

cluster="${KIND_CLUSTER_NAME:-paved-road}"
image="paved-road/hello:dev"

docker build --quiet --tag "$image" services/hello
kind load docker-image "$image" --name "$cluster"

# The token is generated once and lives only in the cluster.
if ! "${kubectl[@]}" get secret hello >/dev/null 2>&1; then
  openssl rand -hex 24 | tr -d '\n' |
    "${kubectl[@]}" create secret generic hello --from-file=API_TOKEN=/dev/stdin
fi

"${kubectl[@]}" apply -k "services/hello/k8s/overlays/$environment"
# The tag never changes, so restart the Pods to pick up the new image.
"${kubectl[@]}" rollout restart deployment/hello
"${kubectl[@]}" rollout status deployment/hello --timeout=120s
