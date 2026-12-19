#!/usr/bin/env bash
# Renders the shared chart for every service and checks that its guardrails hold.
set -euo pipefail
cd "$(dirname "$0")/.."

chart=platform/charts/service
fail() { echo "FAIL $1" >&2; exit 1; }
contains() { [[ "$output" == *"$1"* ]] || fail "$2"; }

services=0
for file in services/*/deploy/values.yaml workflows/deploy/values.yaml; do
  folder="$(dirname "$file")"
  for environment in dev preview; do
    values=(--values "$file")
    if [ -f "$folder/values-$environment.yaml" ]; then values+=(--values "$folder/values-$environment.yaml"); fi
    helm lint "$chart" "${values[@]}" --set image.tag=test --strict --quiet
    output="$(helm template example "$chart" "${values[@]}" --set image.tag=test)"
    contains "runAsNonRoot: true" "$folder may run as root"
    contains "readOnlyRootFilesystem: true" "$folder has a writable file system"
    contains "readinessProbe:" "$folder has no readiness probe"
  done
  services=$((services + 1))
done
echo "ok   $services services render for dev and preview with the safe defaults"

# Uses the hello service with extra options.
render() { helm template example "$chart" --values services/hello/deploy/values.yaml --set image.tag=test "$@" 2>&1; }
rejects() {
  local name="$1"
  shift
  if render "$@" >/dev/null; then fail "$name was accepted"; fi
  echo "ok   rejected: $name"
}
rejects "no image tag" --set image.tag=
rejects "the latest tag" --set image.tag=latest
rejects "a misspelled setting" --set replica=3
rejects "removing the memory limit" --set resources.limits.memory=null

output="$(render --set replicas=5 --set resources.limits.memory=1Gi)"
contains "replicas: 5" "replicas cannot be changed"
contains "memory: 1Gi" "the memory limit cannot be changed"
echo "ok   a service can override the defaults"

[[ "$(render)" != *"name: metrics"* ]] || fail "the metrics port is on by default"
output="$(render --set metrics.enabled=true --set metrics.port=9999)"
contains "name: metrics" "there is no metrics port"
contains 'value: "9999"' "the service is not told its metrics port"
echo "ok   metrics are opt-in"

checksum() { render "$@" | grep checksum/config; }
[ "$(checksum)" = "$(checksum)" ] || fail "the same config gives different Pods"
[ "$(checksum)" != "$(checksum --set config.GREETING=changed)" ] || fail "a config change does not replace the Pods"
echo "ok   a config change replaces the Pods"
