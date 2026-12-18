#!/usr/bin/env bash
# Checks the Job, the CronJob, retries, the schedule and automatic cleanup.
# Run `make postgres` and `make jobs` first.
set -euo pipefail
cd "$(dirname "$0")/.."

kubectl=(kubectl --context "kind-${KIND_CLUSTER_NAME:-paved-road}" --namespace dev)
jobs=services/hello/jobs

sql() { "${kubectl[@]}" exec postgres-1 -c postgres -- psql -d app -v ON_ERROR_STOP=1 -qtAc "$1"; }
fail() { echo "FAIL $1" >&2; exit 1; }
cleanup() {
  "${kubectl[@]}" delete cronjob,job -l paved-road/test=jobs --ignore-not-found --wait=false >/dev/null
}
trap cleanup EXIT
cleanup

# Prints a copy of a manifest with a test name, a test label and extra JSON patch operations.
copy() {
  kubectl patch --local -f "$jobs/$1" --type=json -o yaml -p "[
    {\"op\":\"replace\",\"path\":\"/metadata/name\",\"value\":\"$2\"},
    {\"op\":\"add\",\"path\":\"/metadata/labels\",\"value\":{\"paved-road/test\":\"jobs\"}},
    $3
  ]"
}

copy add-visits-index.yaml test-cleanup '{"op":"replace","path":"/spec/ttlSecondsAfterFinished","value":1}' |
  "${kubectl[@]}" apply -f - >/dev/null
copy add-visits-index.yaml test-retries '{"op":"replace","path":"/spec/backoffLimit","value":1},
  {"op":"replace","path":"/spec/template/spec/containers/0/args","value":["exit 1"]}' |
  "${kubectl[@]}" apply -f - >/dev/null
copy delete-old-visits.yaml test-schedule '{"op":"replace","path":"/spec/schedule","value":"* * * * *"}' |
  "${kubectl[@]}" apply -f - >/dev/null

"${kubectl[@]}" wait --for=delete job/test-cleanup --timeout=90s >/dev/null
[ "$(sql "SELECT count(*) FROM pg_indexes WHERE indexname = 'visits_visited_at'")" = 1 ] ||
  fail "the Job did not create the index"
echo "ok   the Job created the index and was deleted after it finished"

"${kubectl[@]}" wait --for=condition=Failed job/test-retries --timeout=90s >/dev/null
[ "$("${kubectl[@]}" get job test-retries -o jsonpath='{.status.failed}')" = 2 ] ||
  fail "backoffLimit 1 should give 2 failed Pods"
echo "ok   backoffLimit 1 gives one retry, then the Job fails"

sql "INSERT INTO visits (visited_at) VALUES (now() - interval '31 days'), (now())"
recent="$(sql "SELECT count(*) FROM visits WHERE visited_at >= now() - interval '30 days'")"
"${kubectl[@]}" create job test-manual --from=cronjob/delete-old-visits >/dev/null
"${kubectl[@]}" label job test-manual paved-road/test=jobs >/dev/null
"${kubectl[@]}" wait --for=condition=Complete job/test-manual --timeout=90s >/dev/null
[ "$(sql "SELECT count(*) FROM visits")" = "$recent" ] || fail "the cleanup deleted the wrong rows"
echo "ok   the CronJob deletes old visits and keeps recent ones"

"${kubectl[@]}" wait --for=jsonpath='{.status.lastSuccessfulTime}' cronjob/test-schedule --timeout=120s >/dev/null
echo "ok   the CronJob runs on its schedule"
