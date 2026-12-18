#!/usr/bin/env bash
# Writes through the hello service, deletes the Postgres Pod and checks the data is still there.
# Run `make postgres` and `make hello` first.
set -euo pipefail

kubectl=(kubectl --context "kind-${KIND_CLUSTER_NAME:-paved-road}" --namespace dev)
port="${POSTGRES_TEST_PORT:-18081}"
url="http://127.0.0.1:$port"

"${kubectl[@]}" port-forward service/hello "$port:80" >/dev/null &
forward=$!
trap 'kill "$forward" 2>/dev/null || true' EXIT
curl -fsS --retry 20 --retry-delay 1 --retry-connrefused "$url" >/dev/null 2>&1

curl -fsS -X POST "$url/visits" >/dev/null
before="$(curl -fsS "$url/visits")"
echo "ok   the service wrote to Postgres ($before)"

old="$("${kubectl[@]}" get pod postgres-1 -o jsonpath='{.metadata.uid}')"
"${kubectl[@]}" delete pod postgres-1 --wait >/dev/null

after=""
for _ in $(seq 120); do
  new="$("${kubectl[@]}" get pod postgres-1 -o jsonpath='{.metadata.uid}' 2>/dev/null || true)"
  if [ -n "$new" ] && [ "$new" != "$old" ] && after="$(curl -fsS "$url/visits" 2>/dev/null)"; then break; fi
  after=""
  sleep 1
done
if [ "$before" != "$after" ]; then
  echo "FAIL data changed after the Pod was replaced: before $before, after ${after:-no answer}"
  exit 1
fi
echo "ok   the operator replaced the Pod and the data survived ($after)"

restarts="$("${kubectl[@]}" get pods -l app.kubernetes.io/name=hello -o jsonpath='{.items[*].status.containerStatuses[0].restartCount}')"
if [[ "$restarts" =~ [1-9] ]]; then
  echo "FAIL the hello service restarted during the outage ($restarts)"
  exit 1
fi
echo "ok   the hello service did not restart during the outage"
