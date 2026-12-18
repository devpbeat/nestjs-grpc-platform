#!/usr/bin/env bash
# Calls the deployed hello service through a port-forward. Run `make hello` first.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/environment.sh

port="${HELLO_TEST_PORT:-18080}"
url="http://127.0.0.1:$port"

"${kubectl[@]}" port-forward service/hello "$port:80" >/dev/null &
forward=$!
trap 'kill "$forward" 2>/dev/null || true' EXIT
curl -fsS --retry 20 --retry-delay 1 --retry-connrefused "$url" >/dev/null 2>&1

expect() {
  local name="$1" expected="$2" actual="$3"
  if [ "$expected" != "$actual" ]; then
    echo "FAIL $name: expected $expected, got $actual"
    exit 1
  fi
  echo "ok   $name"
}

config="$("${kubectl[@]}" get deployment hello \
  -o jsonpath='{.spec.template.spec.containers[0].envFrom[0].configMapRef.name}')"
greeting="$("${kubectl[@]}" get configmap "$config" -o jsonpath='{.data.GREETING}')"
expect "greeting comes from the ConfigMap" "{\"message\":\"$greeting\"}" "$(curl -fsS "$url")"

status() { curl -s -o /dev/null -w '%{http_code}' "$@"; }
expect "a missing token is rejected" 401 "$(status "$url/private")"

token="$("${kubectl[@]}" get secret hello -o jsonpath='{.data.API_TOKEN}' | base64 --decode)"
# Read the header from stdin so the token does not appear in the process list.
expect "the token from the Secret is accepted" 200 \
  "$(printf 'Authorization: Bearer %s' "$token" | status -H @- "$url/private")"
