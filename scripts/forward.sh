#!/usr/bin/env bash
# Keeps a port-forward open until stopped. kubectl ends a port-forward when its Pod is replaced or the
# cluster is slow to answer, so this opens it again.
# Usage: forward.sh <namespace> <service> <local port>:<service port>
set -uo pipefail

namespace="$1" service="$2" ports="$3"
local_port="${ports%%:*}"
delay="${FORWARD_RETRY_DELAY:-2}"
child=""

if nc -z 127.0.0.1 "$local_port" 2>/dev/null; then
  echo "Port $local_port is in use. Stop the program that uses it, or choose another port." >&2
  exit 1
fi
# Without this, stopping the script would leave kubectl running and holding the port.
trap '[ -z "$child" ] || kill "$child" 2>/dev/null; exit 0' INT TERM
while true; do
  kubectl --context "kind-${KIND_CLUSTER_NAME:-paved-road}" --namespace "$namespace" \
    port-forward "service/$service" "$ports" >/dev/null 2>&1 &
  child=$!
  # A trap runs during wait, but not while a command runs in the foreground.
  wait "$child"
  sleep "$delay"
done
