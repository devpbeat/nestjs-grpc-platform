#!/usr/bin/env bash
# Installs pinned versions of Diverge, Traefik and the Gateway API for previews. Safe to run again.
# Usage: install-diverge.sh [--uninstall]
set -euo pipefail
cd "$(dirname "$0")/.."
ENVIRONMENT=dev source scripts/environment.sh

namespace=diverge-system
helm=(helm --kube-context "kind-${KIND_CLUSTER_NAME:-paved-road}" --namespace "$namespace")

if [ "${1:-}" = --uninstall ]; then
  # Diverge has to clean up its previews before it goes away.
  ./scripts/preview.sh delete-all
  "${kubectl[@]}" delete -f platform/diverge/gateway.yaml -f platform/diverge/reader.yaml \
    --ignore-not-found >/dev/null 2>&1 || true
  "${helm[@]}" uninstall diverge traefik --ignore-not-found --wait >/dev/null
  "${kubectl[@]}" delete namespace "$namespace" --ignore-not-found >/dev/null
  echo "Diverge and Traefik are removed. Their resource types stay: deleting one deletes every object of it."
  exit 0
fi

gateway_api="1.7.1"
checksum="cf9ea2a1d53aec68bacc6cc47985cdd8143b6fb217ef6e6944693555acb67f54"
manifest="$(mktemp)"
trap 'rm -f "$manifest"' EXIT
curl -fsSL -o "$manifest" \
  "https://github.com/kubernetes-sigs/gateway-api/releases/download/v$gateway_api/standard-install.yaml"
if ! echo "$checksum  $manifest" | shasum -a 256 -c - >/dev/null; then
  echo "The Gateway API checksum does not match. Nothing was installed." >&2
  exit 1
fi
"${kubectl[@]}" apply --server-side -f "$manifest" >/dev/null

"${helm[@]}" upgrade --install traefik traefik --repo https://traefik.github.io/charts --version 43.3.1 \
  --create-namespace --values platform/diverge/traefik-values.yaml --skip-crds --wait --timeout 100s >/dev/null
# Before Diverge starts, because it reads these types at once.
"${kubectl[@]}" apply -f platform/diverge/reader.yaml >/dev/null
"${helm[@]}" upgrade --install diverge oci://ghcr.io/divergedev/charts/diverge --version 0.39.0 \
  --values platform/diverge/values.yaml --wait --timeout 100s >/dev/null
"${kubectl[@]}" apply -f platform/diverge/gateway.yaml >/dev/null
"${kubectl[@]}" wait --for=condition=Programmed gateway/diverge-gateway --timeout=60s >/dev/null
echo "Diverge is ready. Create a preview with: make preview PR=<number>"
