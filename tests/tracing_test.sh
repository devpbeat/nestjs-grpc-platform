#!/usr/bin/env bash
# Submits a report whose first match fails and checks its trace, as a visitor of Grafana sees it.
# Run `make monitoring`, `make worker`, `make router` and `make intake` first.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/environment.sh

intake_port="${INTAKE_TEST_PORT:-18085}"
grafana_port="${GRAFANA_TEST_PORT:-13001}"
children=()
cleanup() {
  for child in ${children[@]+"${children[@]}"}; do kill "$child" 2>/dev/null || true; done
  "${kubectl[@]}" set env deployment/referral-worker MATCH_FAILURES- >/dev/null || true
}
trap cleanup EXIT
fail() { echo "FAIL $1" >&2; exit 1; }

"${kubectl[@]}" set env deployment/referral-worker MATCH_FAILURES=1 >/dev/null
"${kubectl[@]}" rollout status deployment/referral-worker --timeout=120s >/dev/null
"${kubectl[@]}" port-forward service/intake "$intake_port:50051" >/dev/null 2>&1 &
children+=("$!")
kubectl --context "kind-${KIND_CLUSTER_NAME:-paved-road}" -n monitoring \
  port-forward service/monitoring-grafana "$grafana_port:80" >/dev/null 2>&1 &
children+=("$!")
for port in "$intake_port" "$grafana_port"; do
  for _ in $(seq 40); do nc -z 127.0.0.1 "$port" 2>/dev/null && break; sleep 0.25; done
done

report="trace-$(date +%s)-$$"
grpcurl -plaintext -max-time 20 -import-path proto -proto referrals/intake/v1/intake.proto \
  -d "{\"report\": {\"reportId\": \"$report\", \"primarySite\": \"Lung\", \"text\": \"Xylophonic pattern\",
    \"patient\": {\"familyName\": \"Quixworth\", \"givenName\": \"Zebulina\", \"birthDate\": \"1931-07-23\"}}}" \
  "127.0.0.1:$intake_port" referrals.intake.v1.IntakeService/SubmitReport >/dev/null || fail "intake refused the report"

node - "http://127.0.0.1:$grafana_port/api/datasources/proxy/uid/jaeger" "referral-$report" <<'JS'
const [url, workflowId] = process.argv.slice(2);
const fail = (message) => { console.error(`FAIL ${message}`); process.exit(1); };
const get = (path) => fetch(`${url}${path}`).then((reply) => reply.json()).catch(() => ({}));

async function main() {
  // Services send their spans every few seconds. The workflow span is the last one to end.
  const tags = encodeURIComponent(JSON.stringify({ temporalWorkflowId: workflowId }));
  let spans = [];
  let services = {};
  for (let attempt = 0; attempt < 60; attempt += 1) {
    const found = (await get(`/api/traces?service=intake&lookback=1h&limit=5&tags=${tags}`)).data ?? [];
    if (found.length > 1) fail(`the report has ${found.length} traces`);
    if (found.length) ({ spans, processes: services } = found[0]);
    const names = spans.map((span) => span.operationName);
    if (names.includes('RunWorkflow:importReport') && names.includes('RunActivity:notifyNavigator')
      && spans.some((span) => services[span.processID].serviceName === 'router')) break;
    await new Promise((resolve) => setTimeout(resolve, 1000));
  }

  const present = new Set(spans.map((span) => services[span.processID].serviceName));
  for (const service of ['intake', 'router', 'referral-worker'])
    if (!present.has(service)) fail(`the trace has no span from ${service}: ${[...present]}`);
  for (const step of ['upload', 'map', 'validate', 'matchPatient', 'commit', 'reconcile', 'notifyNavigator'])
    if (!spans.some((span) => span.operationName === `RunActivity:${step}`)) fail(`no span for ${step}`);
  const ids = new Set(spans.map((span) => span.spanID));
  const orphans = spans.filter((span) => span.references.some((reference) => !ids.has(reference.spanID)));
  if (orphans.length) fail(`spans without their parent: ${orphans.map((span) => span.operationName)}`);
  console.log(`ok   one trace with ${spans.length} spans covers intake, the router, the workflow and every activity`);

  const tag = (span, key) => span.tags.find((candidate) => candidate.key === key)?.value;
  const attempts = spans.filter((span) => span.operationName === 'RunActivity:matchPatient')
    .map((span) => `${tag(span, 'temporal.attempt')}:${tag(span, 'error') ?? false}`).sort();
  if (attempts.join() !== '1:true,2:false') fail(`unexpected match attempts: ${attempts}`);
  console.log('ok   the failed match and its retry are separate spans');

  const text = JSON.stringify({ spans, services }).toLowerCase();
  for (const secret of ['quixworth', 'zebulina', '1931-07-23', 'lung', 'xylophonic'])
    if (text.includes(secret)) fail(`the trace contains "${secret}"`);
  console.log('ok   the trace holds no patient fields and no report text');

  // A visitor of Grafana can send any request to the data source, so try to add a span.
  const traceId = 'f00d'.repeat(8);
  const span = { traceId, spanId: 'f00d'.repeat(4), name: 'x', startTimeUnixNano: `${Date.now()}000000`, endTimeUnixNano: `${Date.now()}000000` };
  await fetch(`${url}/v1/traces`, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ resourceSpans: [{ scopeSpans: [{ spans: [span] }] }] }),
  });
  if ((await get(`/api/traces/${traceId}`)).data?.length) fail('a visitor can add spans');
  console.log('ok   a visitor can read traces but not add any');
}
main().catch((error) => fail(error.stack));
JS
