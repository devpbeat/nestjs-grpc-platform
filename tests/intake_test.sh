#!/usr/bin/env bash
# Submits a report over gRPC and follows it until Postgres holds the result.
# Run `make worker`, `make router` and `make intake` first.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/environment.sh
source scripts/temporal-cli.sh

port="${INTAKE_TEST_PORT:-18083}"
"${kubectl[@]}" port-forward service/intake "$port:50051" >/dev/null 2>&1 &
forward=$!
trap 'kill "$forward" 2>/dev/null || true' EXIT

# Sends a JSON request and prints the reply or the error on one line.
submit() {
  grpcurl -plaintext -max-time 20 -import-path proto -proto referrals/intake/v1/intake.proto \
    -emit-defaults -d "$1" "127.0.0.1:$port" referrals.intake.v1.IntakeService/SubmitReport 2>&1 | tr -d '\n '
}
fail() { echo "FAIL $1" >&2; exit 1; }

for _ in $(seq 40); do
  nc -z 127.0.0.1 "$port" 2>/dev/null && break
  sleep 0.25
done

report="intake-$(date +%s)-$$"
request="{\"report\": {\"reportId\": \"$report\", \"primarySite\": \"Breast\", \"text\": \"Synthetic report\",
  \"patient\": {\"familyName\": \"Example\", \"givenName\": \"Ada\", \"birthDate\": \"1970-01-01\"}}}"

reply="$(submit "$request" || true)"
[[ "$reply" == *"\"workflowId\":\"referral-$report\",\"alreadySubmitted\":false"* ]] || fail "unexpected reply: $reply"
echo "ok   the report was accepted over gRPC"
[[ "$reply" == *'"navigatorTeam":"breast-care"'* ]] || fail "the Go router did not choose the team: $reply"
echo "ok   the Go router chose the navigator team"

temporal workflow result --workflow-id "referral-$report" >/dev/null
rows="$("${kubectl[@]}" exec postgres-1 -c postgres -- \
  psql -d pipeline -qtAc "SELECT count(*) FROM referrals WHERE report_id = '$report'")"
[ "$rows" = 1 ] || fail "expected 1 row in Postgres, found $rows"
echo "ok   the workflow finished and stored the report"

reply="$(submit "$request" || true)"
[[ "$reply" == *'"alreadySubmitted":true'* ]] || fail "unexpected reply: $reply"
echo "ok   sending it again after it finished starts nothing"

reply="$(submit '{"report": {"reportId": ""}}' || true)"
[[ "$reply" == *"InvalidArgument"* ]] || fail "unexpected reply: $reply"
echo "ok   an invalid report is rejected with INVALID_ARGUMENT"
