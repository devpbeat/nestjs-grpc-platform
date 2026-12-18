#!/usr/bin/env bash
# Sends a review decision to a waiting workflow. Usage: review.sh <reportId> approve|reject
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/environment.sh
source scripts/temporal-cli.sh

report="${1:-}"
decision="${2:-}"
if [ -z "$report" ] || [[ ! "$decision" =~ ^(approve|reject)$ ]]; then
  echo "Usage: make review REPORT=<reportId> DECISION=approve|reject" >&2
  exit 2
fi

temporal workflow signal --workflow-id "referral-$report" --name review \
  --input "{\"decision\": \"$decision\", \"reviewer\": \"local-user\"}" >/dev/null
echo "Sent $decision for $report"
