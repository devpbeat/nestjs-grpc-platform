#!/usr/bin/env bash
# Sends synthetic reports to intake until stopped, so the dashboard has something to show.
# Every match fails once and is retried. Every eighth report is invalid and gets rejected.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/environment.sh

port="${DEMO_INTAKE_PORT:-18084}"
pause="${DEMO_PAUSE:-1}"
sites=(Breast Lung Colon Prostate Cervix)
run="demo-$(date +%s)"
forward=""

cleanup() {
  trap - EXIT INT TERM
  if [ -n "$forward" ]; then
    kill "$forward" 2>/dev/null || true
    wait "$forward" 2>/dev/null || true
  fi
  "${kubectl[@]}" set env deployment/referral-worker MATCH_FAILURES- >/dev/null || true
}
trap cleanup EXIT
trap 'exit 0' INT TERM

"${kubectl[@]}" set env deployment/referral-worker MATCH_FAILURES=1 >/dev/null
"${kubectl[@]}" rollout status deployment/referral-worker --timeout=120s >/dev/null

echo "Sending reports to intake in $environment (press Ctrl+C to stop)"
count=0
while true; do
  # A port-forward ends when its Pod is replaced, so start it again when needed.
  if [ -z "$forward" ] || ! kill -0 "$forward" 2>/dev/null; then
    "${kubectl[@]}" port-forward service/intake "$port:50051" >/dev/null 2>&1 &
    forward=$!
    sleep 1
  fi
  count=$((count + 1))
  site="${sites[$((count % ${#sites[@]}))]}"
  if [ $((count % 8)) -eq 0 ]; then site=""; fi
  grpcurl -plaintext -max-time 10 -import-path proto -proto referrals/intake/v1/intake.proto \
    -d "{\"report\": {\"reportId\": \"$run-$count\", \"primarySite\": \"$site\", \"text\": \"Synthetic report\",
      \"patient\": {\"familyName\": \"Example\", \"givenName\": \"Ada\", \"birthDate\": \"1970-01-01\"}}}" \
    "127.0.0.1:$port" referrals.intake.v1.IntakeService/SubmitReport >/dev/null 2>&1 || true
  sleep "$pause"
done
