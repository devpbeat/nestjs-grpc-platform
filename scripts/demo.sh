#!/usr/bin/env bash
# Runs the live demo: synthetic traffic plus the dashboard. With --public it also opens a temporary
# public link through a Cloudflare quick tunnel. Everything stops with Ctrl+C.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/environment.sh

public="${1:-}"
port="${DEMO_GRAFANA_PORT:-3300}"
work="$(mktemp -d)"
children=()

cleanup() {
  trap - EXIT INT TERM
  # The long form is for macOS: its old bash calls an empty list an error.
  for child in ${children[@]+"${children[@]}"}; do kill "$child" 2>/dev/null || true; done
  wait 2>/dev/null || true
  rm -rf "$work"
  echo "Demo stopped"
}
trap cleanup EXIT
trap 'exit 0' INT TERM

if nc -z 127.0.0.1 "$port" 2>/dev/null; then
  echo "Port $port is in use. Stop that program or set DEMO_GRAFANA_PORT." >&2
  exit 1
fi
kubectl --context "kind-${KIND_CLUSTER_NAME:-paved-road}" -n monitoring \
  port-forward service/monitoring-grafana "$port:80" >/dev/null 2>"$work/grafana.log" &
grafana=$!
children+=("$grafana")
for _ in $(seq 40); do
  curl -fsS "http://127.0.0.1:$port/api/health" >/dev/null 2>&1 && break
  kill -0 "$grafana" 2>/dev/null || { cat "$work/grafana.log" >&2; exit 1; }
  sleep 0.5
done
echo "Dashboard: http://localhost:$port"

if [ "$public" = --public ]; then
  # Never tunnel something that a visitor could change.
  status="$(curl -s -o /dev/null -w '%{http_code}' -X POST -H 'content-type: application/json' \
    -d '{"dashboard":{"title":"probe"}}' "http://127.0.0.1:$port/api/dashboards/db")"
  [ "$status" = 403 ] || { echo "Grafana is not read-only (HTTP $status), so no public link" >&2; exit 1; }

  cloudflared tunnel --no-autoupdate --url "http://127.0.0.1:$port" >"$work/tunnel.log" 2>&1 &
  tunnel=$!
  children+=("$tunnel")
  link=""
  for _ in $(seq 60); do
    link="$(grep -oE 'https://[a-z0-9-]+\.trycloudflare\.com' "$work/tunnel.log" | grep -v '//api\.' | head -1 || true)"
    [ -n "$link" ] && break
    kill -0 "$tunnel" 2>/dev/null || break
    sleep 0.5
  done
  [ -n "$link" ] || { echo "The tunnel did not start:" >&2; tail -5 "$work/tunnel.log" >&2; exit 1; }
  echo "Public link: $link (anyone with it can watch, until you stop the demo)"
fi

./scripts/demo-traffic.sh &
children+=("$!")
wait "$!"
