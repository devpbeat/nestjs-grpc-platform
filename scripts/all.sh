#!/usr/bin/env bash
# Installs what is missing, opens every UI and sends synthetic traffic, all in this terminal.
# Ctrl+C stops the UIs and the traffic. The cluster keeps running.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/environment.sh
cluster=(kubectl --context "kind-${KIND_CLUSTER_NAME:-paved-road}")

children=()
cleanup() {
  trap - EXIT INT TERM
  # The long form is for macOS: its old bash calls an empty list an error.
  for child in ${children[@]+"${children[@]}"}; do kill "$child" 2>/dev/null || true; done
  wait 2>/dev/null || true
  echo "Stopped. The cluster keeps running, and make down deletes it."
}
trap cleanup EXIT
trap 'exit 0' INT TERM

if ! kind get clusters 2>/dev/null | grep -qx "${KIND_CLUSTER_NAME:-paved-road}" ||
  ! "${kubectl[@]}" get deployment intake >/dev/null 2>&1; then
  ./scripts/quickstart.sh
fi
echo "Waiting until everything is ready"
for namespace in "$environment" temporal monitoring; do
  "${cluster[@]}" --namespace "$namespace" wait --for=condition=Available deployment --all \
    --timeout=300s >/dev/null
done

# Name, namespace, service, ports, path. Argo CD only when it is installed.
uis=("Grafana monitoring monitoring-grafana 3300:80 /api/health"
  "Temporal temporal temporal-web 8233:8080 /"
  "Codec $environment referral-worker 8888:8080 /")
if "${cluster[@]}" get namespace argocd >/dev/null 2>&1; then
  uis+=("Argo-CD argocd argocd-server 8090:80 /healthz")
fi
for ui in "${uis[@]}"; do
  read -r name namespace service ports path <<<"$ui"
  ./scripts/forward.sh "$namespace" "$service" "$ports" &
  children+=("$!")
done
for ui in "${uis[@]}"; do
  read -r name namespace service ports path <<<"$ui"
  url="http://localhost:${ports%%:*}"
  curl -fsS --retry 30 --retry-delay 1 --retry-all-errors -o /dev/null "$url$path" 2>/dev/null ||
    { echo "$name does not answer on $url" >&2; exit 1; }
  printf '  %-9s %s\n' "${name/-/ }" "$url"
done

./scripts/demo-traffic.sh &
children+=("$!")
wait
