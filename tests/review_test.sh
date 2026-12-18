#!/usr/bin/env bash
# Sends two uncertain matches, approves one and rejects the other. Run `make worker` first.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/environment.sh
source scripts/temporal-cli.sh

review() {
  local decision="$1" expected="$2"
  local report="review-$decision-$(date +%s)-$$"
  local workflow="referral-$report" progress="" result rows

  temporal workflow start --type importReport --task-queue referrals --workflow-id "$workflow" --input "{
    \"reportId\": \"$report\",
    \"patient\": {\"familyName\": \"Example\", \"givenName\": \"Ada\", \"birthDate\": \"\"},
    \"primarySite\": \"Breast\",
    \"text\": \"Synthetic pathology report\"
  }" >/dev/null

  for _ in $(seq 30); do
    progress="$(temporal workflow query --workflow-id "$workflow" --type progress --output json 2>/dev/null | tr -d ' \n' || true)"
    [[ "$progress" == *'"review":"waiting"'* ]] && break
    sleep 1
  done
  [[ "$progress" == *'"review":"waiting"'* ]] || { echo "FAIL $decision: not waiting: $progress" >&2; return 1; }

  ./scripts/review.sh "$report" "$decision" >/dev/null
  result="$(temporal workflow result --workflow-id "$workflow" --output json | tr -d ' \n')"
  [[ "$result" == *"\"status\":\"$expected\""* ]] || { echo "FAIL $decision: $result" >&2; return 1; }

  rows="$("${kubectl[@]}" exec postgres-1 -c postgres -- \
    psql -d pipeline -qtAc "SELECT count(*) FROM referrals WHERE report_id = '$report'")"
  echo "ok   $decision: waited, then finished as $expected with $rows row(s) stored"
  [ "$rows" = "$3" ] || { echo "FAIL $decision: expected $3 row(s)" >&2; return 1; }
}

review approve imported 1 & approve=$!
review reject rejected 0 & reject=$!
failed=0
wait "$approve" || failed=1
wait "$reject" || failed=1
exit "$failed"
