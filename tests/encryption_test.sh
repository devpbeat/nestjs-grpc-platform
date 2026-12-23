#!/usr/bin/env bash
# Checks that Temporal stores workflow payloads only encrypted. Run `make worker` first.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/environment.sh
source scripts/temporal-cli.sh

report="encryption-$(date +%s)-$$"
name="Encryptiontest"
input() {
  printf '{"reportId": "%s", "patient": {"familyName": "%s", "givenName": "Ada", "birthDate": "1970-01-01"},
    "primarySite": "Breast", "text": "Synthetic pathology report"}' "$1" "$name"
}
fail() { echo "FAIL $*" >&2; exit 1; }
finished() {
  local result
  result="$(temporal workflow result --workflow-id "referral-$1" --output json | tr -d ' \n')"
  [[ "$result" == *'"status":"imported"'* ]] || fail "$1 did not finish: $result"
}

# Started through the codec server, as intake does with its own copy of the key.
temporal workflow start --type importReport --task-queue referrals --workflow-id "referral-$report" \
  --input "$(input "$report")" >/dev/null
finished "$report"
echo "ok   an encrypted workflow finishes, and the CLI reads its result through the codec server"

# The history as Temporal stores it, read without the codec server.
history="$(temporal_raw workflow show --workflow-id "referral-$report" --output json --no-json-shorthand-payloads)"
# Headers are the exception: the tracing context that links the spans of a report (only IDs) is
# stored as written. So nothing but IDs may go into a header.
data='[paths(objects and has("metadata") and has("data")) as $path | select($path | index("header") | not)
  | getpath($path)]'
count="$(jq "$data | length" <<<"$history")"
encodings="$(jq -r "$data | map(.metadata.encoding | @base64d) | unique | join(\",\")" <<<"$history")"
[ "$count" -gt 10 ] || fail "expected the payloads of every step, found $count"
[ "$encodings" = "binary/encrypted" ] || fail "payloads stored as: $encodings"
if jq -r '.. | objects | select(has("metadata") and has("data")) | .data | @base64d' <<<"$history" |
  grep -aq "$name"; then
  fail "the patient's name is readable in Temporal"
fi
echo "ok   Temporal stores all $count payloads encrypted, and the name appears nowhere, headers included"

# Started without the codec server: like a workflow that was running before encryption was turned on.
temporal_raw workflow start --type importReport --task-queue referrals --workflow-id "referral-$report-plain" \
  --input "$(input "$report-plain")" >/dev/null
finished "$report-plain"
echo "ok   a workflow started with plain payloads still finishes"
