#!/usr/bin/env bash
# Installs the CloudNativePG operator and creates a Postgres cluster in ENVIRONMENT (dev by default).
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/environment.sh

version="1.31.0"
checksum="8c21ba315125dc9b32f7c7e91dd25afd417b13865d5d4b1fd924b3387a404520"

manifest="$(mktemp)"
trap 'rm -f "$manifest"' EXIT
curl -fsSL -o "$manifest" \
  "https://github.com/cloudnative-pg/cloudnative-pg/releases/download/v$version/cnpg-$version.yaml"
if ! echo "$checksum  $manifest" | shasum -a 256 -c - >/dev/null; then
  echo "CloudNativePG checksum does not match. Nothing was installed." >&2
  exit 1
fi

# Server-side apply: the CRDs are too large for the annotation that client-side apply stores.
# The manifest sets its own namespace, so this call must not pass one.
kubectl --context "kind-${KIND_CLUSTER_NAME:-paved-road}" apply --server-side -f "$manifest" >/dev/null
"${kubectl[@]}" --namespace cnpg-system rollout status deployment/cnpg-controller-manager --timeout=180s

"${kubectl[@]}" apply -f platform/postgres/cluster.yaml
"${kubectl[@]}" wait --for=condition=Ready cluster/postgres --timeout=300s
