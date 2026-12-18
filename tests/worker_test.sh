#!/usr/bin/env bash
# Runs one report through the deployed worker. Run `make temporal` and `make worker` first.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/environment.sh

report="test-$(date +%s)-$$"
submit() { "${kubectl[@]}" exec deployment/referral-worker -- node dist/submit.js "$report" 2>&1; }

result="$(submit)"
[[ "$result" == *"\"recordId\":\"record-$report\""* ]] || { echo "FAIL unexpected result: $result" >&2; exit 1; }
echo "ok   the pipeline finished ($result)"

if second="$(submit)"; then
  echo "FAIL the same report ran twice: $second" >&2
  exit 1
fi
[[ "$second" == *"already started"* ]] || { echo "FAIL unexpected error: $second" >&2; exit 1; }
echo "ok   the same report cannot start a second workflow"
