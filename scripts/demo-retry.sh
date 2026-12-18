#!/usr/bin/env bash
# Makes the match step fail 4 times, deletes the worker Pod during the retries and checks that the
# workflow still finishes without repeating earlier steps. Run `make worker` first.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/environment.sh

failures=4
report="retry-$(date +%s)-$$"
workflow="referral-$report"
temporal() {
  kubectl --context "kind-${KIND_CLUSTER_NAME:-paved-road}" -n temporal exec deployment/temporal-admintools -- \
    temporal "$@" --namespace "referrals-$environment"
}
pending_attempt() {
  temporal workflow describe --workflow-id "$workflow" --output json |
    node -e 'const d=JSON.parse(require("fs").readFileSync(0));console.log(d.pendingActivities?.[0]?.attempt??0)'
}
restore() {
  "${kubectl[@]}" set env deployment/referral-worker MATCH_FAILURES- >/dev/null
  "${kubectl[@]}" rollout status deployment/referral-worker --timeout=120s >/dev/null
}
trap restore EXIT

"${kubectl[@]}" set env deployment/referral-worker MATCH_FAILURES="$failures" >/dev/null
"${kubectl[@]}" rollout status deployment/referral-worker --timeout=120s >/dev/null
# A worker that is shutting down can still take one last task, and the old one has no failure flag.
# The rollout does not wait for it, so wait until only the new Pod is left.
pods=""
for _ in $(seq 120); do
  pods="$("${kubectl[@]}" get pods -l app.kubernetes.io/name=referral-worker -o name | wc -l | tr -d ' ')"
  [ "$pods" = 1 ] && break
  sleep 0.5
done
[ "$pods" = 1 ] || { echo "FAIL the old worker did not stop" >&2; exit 1; }

temporal workflow start --type importReport --task-queue referrals --workflow-id "$workflow" --input "{
  \"reportId\": \"$report\",
  \"patient\": {\"familyName\": \"Example\", \"givenName\": \"Ada\", \"birthDate\": \"1970-01-01\"},
  \"primarySite\": \"Breast\",
  \"text\": \"Synthetic pathology report\"
}" >/dev/null
echo "Started $workflow"

for _ in $(seq 60); do
  attempt="$(pending_attempt)"
  [ "$attempt" -ge 3 ] && break
  sleep 0.5
done
[ "$attempt" -ge 3 ] || { echo "FAIL the match step was not retried" >&2; exit 1; }
echo "ok   the match step is failing and being retried (attempt $attempt)"

"${kubectl[@]}" delete pod -l app.kubernetes.io/name=referral-worker --wait=false >/dev/null
echo "     deleted the worker Pod"

temporal workflow result --workflow-id "$workflow" >/dev/null
temporal workflow show --workflow-id "$workflow" --output json | node -e '
  const { events } = JSON.parse(require("fs").readFileSync(0));
  const steps = new Map();
  for (const event of events) {
    const scheduled = event.activityTaskScheduledEventAttributes;
    if (scheduled) steps.set(event.eventId, { name: scheduled.activityType.name, attempt: 0 });
    const started = event.activityTaskStartedEventAttributes;
    if (started) steps.get(started.scheduledEventId).attempt = started.attempt ?? 1;
  }
  const list = [...steps.values()];
  for (const { name, attempt } of list) console.log(`     ${name}: ${attempt} attempt(s)`);
  const match = list.find((step) => step.name === "matchPatient");
  const others = list.filter((step) => step !== match);
  const expected = Number(process.argv[1]) + 1;
  if (list.length !== 7 || match.attempt !== expected || others.some((step) => step.attempt !== 1)) {
    console.error("FAIL unexpected number of attempts");
    process.exit(1);
  }
' "$failures"
echo "ok   the workflow finished on a new worker, and no finished step ran again"
