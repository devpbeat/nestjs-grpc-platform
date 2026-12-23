#!/usr/bin/env bash
# Checks the Web UI, the Temporal namespaces and that state is stored in Postgres.
# Run `make temporal` first.
set -euo pipefail

kubectl=(kubectl --context "kind-${KIND_CLUSTER_NAME:-paved-road}" --namespace temporal)
port="${TEMPORAL_TEST_PORT:-18082}"

"${kubectl[@]}" port-forward service/temporal-web "$port:8080" >/dev/null &
forward=$!
trap 'kill "$forward" 2>/dev/null || true' EXIT
curl -fsS --retry 30 --retry-delay 1 --retry-connrefused "http://127.0.0.1:$port/healthz" >/dev/null 2>&1
echo "ok   the Web UI answers through a port-forward"

# The UI opens this namespace first. Its own default, "default", does not exist here.
opens="$(curl -fsS "http://127.0.0.1:$port/api/v1/settings" | jq -r .DefaultNamespace)"
[ "$opens" = referrals-dev ] || { echo "FAIL the Web UI opens the namespace '$opens'" >&2; exit 1; }
echo "ok   the Web UI opens referrals-dev"

# Payloads are encrypted. The browser decrypts them through the codec server that make temporal-ui opens.
codec="$(curl -fsS "http://127.0.0.1:$port/api/v1/settings" | jq -r .Codec.Endpoint)"
[ "$codec" = http://localhost:8888 ] || { echo "FAIL the Web UI's codec endpoint is '$codec'" >&2; exit 1; }
echo "ok   the Web UI decrypts payloads through http://localhost:8888"

namespaces="$(curl -fsS "http://127.0.0.1:$port/api/v1/namespaces")"
for name in referrals-dev referrals-preview; do
  [[ "$namespaces" == *"\"$name\""* ]] || { echo "FAIL Temporal namespace $name is missing" >&2; exit 1; }
  echo "ok   Temporal namespace $name exists"
done

stored="$("${kubectl[@]}" exec temporal-postgres-1 -c postgres -- \
  psql -d temporal -qtAc "SELECT count(*) FROM namespaces WHERE name LIKE 'referrals-%'")"
[ "$stored" = 2 ] || { echo "FAIL expected 2 namespaces in Postgres, found $stored" >&2; exit 1; }
echo "ok   Temporal stores its state in Postgres"
