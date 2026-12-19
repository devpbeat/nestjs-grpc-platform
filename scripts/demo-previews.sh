#!/usr/bin/env bash
# Runs two previews at once next to dev, proves that they are isolated and removes them again.
# The two pull requests are local clones with a small change each. Nothing is sent to GitHub.
# Run `make worker router intake` and `make previews` first.
set -euo pipefail
cd "$(dirname "$0")/.."
ENVIRONMENT=dev source scripts/environment.sh
source scripts/temporal-cli.sh
source scripts/atlas.sh

port="${PREVIEW_PORT:-18085}"
work="$(mktemp -d)"
forward=""
cleanup() {
  trap - EXIT
  [ -z "$forward" ] || kill "$forward" 2>/dev/null || true
  for number in 9001 9002; do ./scripts/preview.sh delete "$number" >/dev/null || true; done
  stop_dev_database
  rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 130' INT TERM
fail() { echo "FAIL $1" >&2; exit 1; }

base="$(git rev-parse HEAD)"
# Usage: change <number> <file> <sed expression>. Commits a change of one file.
change() {
  sed -i.bak "$3" "$work/$1/$2" && rm "$work/$1/$2.bak"
  commit "$1"
}
# Usage: add_migration <number> <SQL>
add_migration() {
  echo "$2" >"$work/$1/db/pipeline/migrations/29990101000000_demo.sql"
  atlas "$work/$1/db/pipeline" migrate hash --env ci
  commit "$1"
}
commit() {
  git -C "$work/$1" add --all
  git -C "$work/$1" -c user.name=demo -c user.email=demo@example.invalid commit --quiet --message demo ||
    fail "the demo change for $1 no longer applies"
}
sql() { "${kubectl[@]}" exec postgres-1 -c postgres -- psql -d pipeline -v ON_ERROR_STOP=1 -qtAc "$1"; }

start_dev_database
for number in 9001 9002; do git clone --quiet . "$work/$number"; done
change 9001 workflows/src/activities.ts 's#`reports/#`preview-9001/#'
change 9002 services/intake-nest/src/validate.ts "s#'report is required'#'report is required (preview 9002)'#"
add_migration 9001 "ALTER TABLE referrals ADD COLUMN demo_note text;"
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

expect "pr-9001 accepts a report that dev does not get" pr-9001 "${request/$report/$report-c}" "$report-c"
temporal workflow result --workflow-id "referrals-pr-9001-$report-c" >/dev/null
[ "$(sql "SELECT (SELECT count(*) FROM preview_pr_9001.referrals WHERE report_id = '$report-c'),
  (SELECT count(*) FROM public.referrals WHERE report_id = '$report-c')")" = "1|0" ] ||
  fail "the report is not only in the schema of pr-9001"
echo "ok   the report is in the schema of pr-9001 and not in the one of dev"

# A second commit for 9002, with another migration under the same version number as the one of 9001.
add_migration 9002 "CREATE TABLE demo_items (id int PRIMARY KEY);"
./scripts/preview.sh create-from 9002 "$work/9002" "$base"
found="$(sql "SELECT table_schema || '.' || table_name || '.' || column_name FROM information_schema.columns
  WHERE column_name = 'demo_note' OR table_name = 'demo_items' ORDER BY 1" | tr '\n' ' ')"
[ "$found" = "preview_pr_9001.referrals.demo_note preview_pr_9002.demo_items.id " ] ||
  fail "the migrations ended up in: $found"
echo "ok   two previews run different migrations at the same time, and dev has neither"
if sql "SET ROLE preview_pr_9001; SELECT count(*) FROM public.referrals" >/dev/null 2>&1; then
  fail "the user of pr-9001 can read the reports of dev"
fi
echo "ok   the user of pr-9001 cannot read the reports of dev"
expect "pr-9002 accepts a report with its own worker" pr-9002 "$request" "\"referrals-pr-9002-$report\""
expect_workers "only its own worker took it" "referrals-pr-9002-$report" pr-9002-referral-worker-referral-worker

./scripts/preview.sh sync
left="$("${kubectl[@]}" get deployments,services,grpcroutes,httproutes,secrets,configmaps,atlasmigrations -o name | grep -E 'pr-900[12]' || true)"
left+="$(sql "SELECT nspname FROM pg_namespace WHERE nspname ~ 'pr_900[12]' UNION ALL
  SELECT rolname FROM pg_roles WHERE rolname ~ 'pr_900[12]'")"
[ "$(sql "SELECT to_regclass('public.referrals')")" = referrals ] || fail "the tables of dev are gone"
[ -z "$left" ] || fail "something is left: $left"
expect "after the pull requests are closed, the header reaches dev again" pr-9002 "$second" '"alreadySubmitted": true'
