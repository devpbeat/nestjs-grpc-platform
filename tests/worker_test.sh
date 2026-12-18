#!/usr/bin/env bash
# Runs one report through the deployed worker. Run `make postgres`, `make temporal` and
# `make worker` first.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/environment.sh

report="test-$(date +%s)-$$"
submit() { "${kubectl[@]}" exec deployment/referral-worker -- node dist/submit.js "$report" 2>&1; }

result="$(submit)"
[[ "$result" == *"\"reportId\":\"$report\""* ]] || { echo "FAIL unexpected result: $result" >&2; exit 1; }
echo "ok   the pipeline finished ($result)"

record="$(sed -E 's/.*"recordId":"([^"]+)".*/\1/' <<<"$result")"
stored="$("${kubectl[@]}" exec postgres-1 -c postgres -- \
  psql -d pipeline -qtAc "SELECT record_id FROM referrals WHERE report_id = '$report'")"
[ "$stored" = "$record" ] || { echo "FAIL Postgres has '$stored', expected '$record'" >&2; exit 1; }
echo "ok   Postgres holds one row for the report"

if second="$(submit)"; then
  echo "FAIL the same report ran twice: $second" >&2
  exit 1
fi
[[ "$second" == *"already started"* ]] || { echo "FAIL unexpected error: $second" >&2; exit 1; }
echo "ok   the same report cannot start a second workflow"
