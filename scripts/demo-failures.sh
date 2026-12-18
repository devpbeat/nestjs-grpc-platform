#!/usr/bin/env bash
# Breaks disposable copies of the hello Deployment and waits for Kubernetes to react.
# Usage: demo-failures.sh [readiness|liveness|memory]   (default: all three)
# The real hello service is not touched. Run `make hello` first.
set -euo pipefail
cd "$(dirname "$0")/.."

kubectl=(kubectl --context "kind-${KIND_CLUSTER_NAME:-paved-road}" --namespace dev)
container="/spec/template/spec/containers/0"

cleanup() {
  "${kubectl[@]}" delete deployment,service -l paved-road/demo=failure \
    --ignore-not-found --wait=false >/dev/null
}

# Deploys a copy named hello-<demo> with one extra JSON patch operation.
deploy_copy() {
  local name="hello-$1" operation="$2"
  local label="app.kubernetes.io~1name"
  "${kubectl[@]}" get deployment hello -o yaml | kubectl patch --local -f - --type=json -o yaml -p "[
    {\"op\":\"remove\",\"path\":\"/metadata/annotations\"},
    {\"op\":\"remove\",\"path\":\"/metadata/resourceVersion\"},
    {\"op\":\"remove\",\"path\":\"/metadata/uid\"},
    {\"op\":\"remove\",\"path\":\"/status\"},
    {\"op\":\"replace\",\"path\":\"/metadata/name\",\"value\":\"$name\"},
    {\"op\":\"add\",\"path\":\"/metadata/labels/paved-road~1demo\",\"value\":\"failure\"},
    {\"op\":\"replace\",\"path\":\"/spec/replicas\",\"value\":1},
    {\"op\":\"replace\",\"path\":\"/spec/selector/matchLabels/$label\",\"value\":\"$name\"},
    {\"op\":\"replace\",\"path\":\"/spec/template/metadata/labels/$label\",\"value\":\"$name\"},
    $operation
  ]" | "${kubectl[@]}" apply -f - >/dev/null
}

# Waits until a Pod field of the copy matches a pattern, then prints it.
wait_for() {
  local name="hello-$1" path="$2" pattern="$3" message="$4" value=""
  for _ in $(seq 90); do
    value="$("${kubectl[@]}" get pods -l "app.kubernetes.io/name=$name" -o jsonpath="$path" 2>/dev/null || true)"
    if [[ "$value" =~ $pattern ]]; then
      echo "ok   $1: $message ($value)"
      return 0
    fi
    sleep 1
  done
  echo "FAIL $1: $message (last value: ${value:-none})" >&2
  return 1
}

# A new Pod is also "not ready" before its first probe, so wait for a recorded failure.
wait_for_probe_failure() {
  local pod=""
  for _ in $(seq 90); do
    pod="$("${kubectl[@]}" get pods -l app.kubernetes.io/name=hello-readiness -o name)"
    if [ -n "$pod" ] && "${kubectl[@]}" get events \
      --field-selector "involvedObject.name=${pod#pod/},reason=Unhealthy" -o name | grep . >/dev/null; then
      return 0
    fi
    sleep 1
  done
  echo "FAIL readiness: no probe failure was recorded" >&2
  return 1
}

status="{.items[0].status.containerStatuses[0]"

demo_readiness() {
  deploy_copy readiness "{\"op\":\"replace\",\"path\":\"$container/readinessProbe/httpGet/path\",\"value\":\"/missing\"}"
  "${kubectl[@]}" expose deployment hello-readiness --port 80 --target-port http \
    -l paved-road/demo=failure >/dev/null
  wait_for_probe_failure
  wait_for readiness "$status.ready}" '^false$' "the Pod is running but not ready"
  wait_for readiness "$status.restartCount}" '^0$' "the container is not restarted"
  local ready
  ready="$("${kubectl[@]}" get endpointslices -l kubernetes.io/service-name=hello-readiness \
    -o jsonpath='{.items[0].endpoints[0].conditions.ready}')"
  [ "$ready" = false ] || { echo "FAIL readiness: the endpoint is ready=$ready" >&2; return 1; }
  echo "ok   readiness: the Service sends it no traffic (endpoint ready=false)"
}

demo_liveness() {
  deploy_copy liveness "{\"op\":\"replace\",\"path\":\"$container/livenessProbe/httpGet/path\",\"value\":\"/missing\"}"
  wait_for liveness "$status.restartCount}" '^[1-9]' "the container is restarted"
}

demo_memory() {
  local code="const held = []; setInterval(() => held.push(Buffer.alloc(16 * 1024 * 1024, 1)), 100)"
  deploy_copy memory "{\"op\":\"add\",\"path\":\"$container/command\",\"value\":[\"node\",\"-e\",\"$code\"]}"
  wait_for memory "$status.lastState.terminated.reason} $status.lastState.terminated.exitCode}" \
    '^OOMKilled 137$' "the container is killed at its memory limit"
}

trap cleanup EXIT
if [ $# -gt 0 ]; then
  case "$1" in
    readiness | liveness | memory) "demo_$1" ;;
    *) echo "Usage: $0 [readiness|liveness|memory]" >&2; exit 2 ;;
  esac
  exit
fi

demo_readiness & readiness=$!
demo_liveness & liveness=$!
demo_memory & memory=$!
failed=0
for demo in "$readiness" "$liveness" "$memory"; do wait "$demo" || failed=1; done
exit "$failed"
