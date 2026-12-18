#!/usr/bin/env bash
# Builds the hello image, loads it into kind and deploys it to the dev namespace.
set -euo pipefail
cd "$(dirname "$0")/.."

cluster="${KIND_CLUSTER_NAME:-paved-road}"
kubectl=(kubectl --context "kind-$cluster" --namespace dev)
image="paved-road/hello:dev"

docker build --quiet --tag "$image" services/hello
kind load docker-image "$image" --name "$cluster"

# The token is generated once and lives only in the cluster.
if ! "${kubectl[@]}" get secret hello >/dev/null 2>&1; then
  openssl rand -hex 24 | tr -d '\n' |
    "${kubectl[@]}" create secret generic hello --from-file=API_TOKEN=/dev/stdin
fi

"${kubectl[@]}" apply -f services/hello/k8s
# The tag never changes, so restart the Pods to pick up the new image and config.
"${kubectl[@]}" rollout restart deployment/hello
"${kubectl[@]}" rollout status deployment/hello --timeout=120s
