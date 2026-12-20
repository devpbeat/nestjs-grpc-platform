#!/usr/bin/env bash
# Runs two previews at once next to dev, proves that they are isolated and removes them again.
# The two pull requests are local clones with a small change each. Nothing is sent to GitHub.
# Run `make worker router intake` and `make previews` first.
set -euo pipefail
cd "$(dirname "$0")/.."
ENVIRONMENT=dev source scripts/environment.sh
source scripts/temporal-cli.sh

port="${PREVIEW_PORT:-18085}"
work="$(mktemp -d)"
forward=""
cleanup() {
  trap - EXIT
  [ -z "$forward" ] || kill "$forward" 2>/dev/null || true
  for number in 9001 9002; do ./scripts/preview.sh delete "$number" >/dev/null || true; done
  rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 130' INT TERM
fail() { echo "FAIL $1" >&2; exit 1; }

base="$(git rev-parse HEAD)"
# Usage: pull_request <number> <file> <sed expression>. Creates a clone with one commit on top.
pull_request() {
  git clone --quiet . "$work/$1"
  sed -i.bak "$3" "$work/$1/$2" && rm "$work/$1/$2.bak"
  git -C "$work/$1" -c user.name=demo -c user.email=demo@example.invalid commit --quiet --all --message demo ||
    fail "the demo change for $1 no longer applies"
}
pull_request 9001 workflows/src/activities.ts 's#`reports/#`preview-9001/#'
pull_request 9002 services/intake-nest/src/validate.ts "s#'report is required'#'report is required (preview 9002)'#"
./scripts/preview.sh create-from 9001 "$work/9001" "$base"
./scripts/preview.sh create-from 9002 "$work/9002" "$base"

"${kubectl[@]}" -n diverge-system port-forward service/traefik "$port:80" >/dev/null 2>&1 &
forward=$!
for _ in $(seq 40); do
  nc -z 127.0.0.1 "$port" 2>/dev/null && break
  sleep 0.25
done

# Usage: submit <header value or empty> <json>. Prints the reply or the error on one line.
submit() {
  grpcurl -plaintext -max-time 20 -H "x-preview-env: $1" -import-path proto \
    -proto referrals/intake/v1/intake.proto -emit-defaults -d "$2" \
    "127.0.0.1:$port" referrals.intake.v1.IntakeService/SubmitReport 2>&1 | tr -d '\n' || true
}
# Usage: expect <description> <header value> <json> <expected text>
expect() {
  local reply=""
  # Traefik needs a moment to see a new route.
  for _ in $(seq 20); do
    reply="$(submit "$2" "$3")"
    [[ "$reply" == *"$4"* ]] && { echo "ok   $1"; return; }
    sleep 0.5
  done
  fail "$1. Reply: $reply"
}
# Prints the Pods that worked on a workflow.
workers_of() {
  temporal workflow result --workflow-id "$1" >/dev/null
  temporal workflow show --workflow-id "$1" --output json | node -e '
    const { events } = JSON.parse(require("fs").readFileSync(0));
    const names = events.flatMap((event) => Object.values(event).map((value) => value?.identity ?? ""));
    console.log([...new Set(names.filter((name) => name.includes("worker")))].join(" "));
  '
}
# Usage: expect_workers <description> <workflow ID> <start of the Pod name>
expect_workers() {
  local workers
  workers="$(workers_of "$2")"
  [[ "$workers" =~ ^[0-9]+@$3-[a-z0-9]+-[a-z0-9]+$ ]] || fail "$1. Workers: $workers"
  echo "ok   $1"
}

expect "the header pr-9002 reaches the new intake" pr-9002 '{}' 'report is required (preview 9002)'
for header in "" pr-9001 pr-4242; do
  reply="$(submit "$header" '{}')"
  [[ "$reply" == *"report is required" ]] || fail "header '$header' reached the wrong version: $reply"
done
echo "ok   no header, another preview and an unknown preview do not reach it"

report="preview-$(date +%s)-$$"
request="{\"report\": {\"reportId\": \"$report\", \"primarySite\": \"Breast\", \"text\": \"Synthetic report\",
  \"patient\": {\"familyName\": \"Example\", \"givenName\": \"Ada\", \"birthDate\": \"1970-01-01\"}}}"
expect "dev accepts a report" "" "$request" "\"referral-$report\""
expect "pr-9001 accepts the same report as a new one" pr-9001 "$request" "\"referrals-pr-9001-$report\""
expect_workers "only the dev worker took the report of dev" "referral-$report" referral-worker
expect_workers "only the preview worker took the report of pr-9001" "referrals-pr-9001-$report" pr-9001-referral-worker-referral-worker
second="${request/$report/$report-b}"
expect "pr-9002 accepts a report" pr-9002 "$second" "\"referral-$report-b\""
expect_workers "pr-9002 did not change the worker, so it shares the one of dev" "referral-$report-b" referral-worker

./scripts/preview.sh sync
left="$("${kubectl[@]}" get deployments,services,grpcroutes,httproutes -o name | grep -E 'pr-900[12]' || true)"
[ -z "$left" ] || fail "something is left: $left"
expect "after the pull requests are closed, the header reaches dev again" pr-9002 "$second" '"alreadySubmitted": true'
