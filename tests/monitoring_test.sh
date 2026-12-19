#!/usr/bin/env bash
# Checks that Prometheus reaches every service and that every dashboard panel has a working query.
# Run `make monitoring`, `make worker` and `make intake` first.
set -euo pipefail
cd "$(dirname "$0")/.."

context="kind-${KIND_CLUSTER_NAME:-paved-road}"
port="${GRAFANA_TEST_PORT:-13000}"
url="http://127.0.0.1:$port"
kubectl --context "$context" -n monitoring port-forward service/monitoring-grafana "$port:80" >/dev/null 2>&1 &
forward=$!
trap 'kill "$forward" 2>/dev/null || true' EXIT
fail() { echo "FAIL $1" >&2; exit 1; }

curl -fsS --retry 40 --retry-delay 1 --retry-all-errors "$url/api/health" >/dev/null 2>&1 || fail "Grafana does not answer"

# The requests below use no password, like a visitor of the dashboard.
node - "$url" <<'JS'
const { readFileSync } = require('node:fs');
const url = process.argv[2];
const fail = (message) => { console.error(`FAIL ${message}`); process.exit(1); };

async function query(expr) {
  const expression = expr.replaceAll('$environment', 'dev').replaceAll('$__rate_interval', '1m');
  const body = new URLSearchParams({ query: expression });
  const response = await fetch(`${url}/api/datasources/proxy/uid/prometheus/api/v1/query`, { method: 'POST', body });
  const reply = await response.json().catch(() => ({}));
  if (reply.status !== 'success') fail(`query failed: ${expression}\n${JSON.stringify(reply)}`);
  return reply.data.result;
}

async function main() {
  for (const service of ['intake', 'referral-worker', 'postgres', 'temporal-frontend', 'temporal-history', 'temporal-matching']) {
    // New targets need a moment to be found and measured for the first time.
    let up = [];
    for (let attempt = 0; attempt < 30 && !up.length; attempt += 1) {
      up = await query(`up{service="${service}"} == 1`);
      if (!up.length) await new Promise((resolve) => setTimeout(resolve, 2000));
    }
    if (!up.length) fail(`Prometheus does not collect from ${service}`);
  }
  console.log('ok   Prometheus collects from intake, the worker, Temporal and Postgres');

  const saved = JSON.parse(readFileSync('platform/monitoring/dashboards/referral-pipeline.json', 'utf8'));
  const response = await fetch(`${url}/api/dashboards/uid/${saved.uid}`);
  if (!response.ok) fail('Grafana did not load the dashboard');
  const live = (await response.json()).dashboard;
  if (JSON.stringify(live.panels.map((panel) => panel.title)) !== JSON.stringify(saved.panels.map((panel) => panel.title)))
    fail('Grafana shows a different dashboard than Git');
  console.log('ok   Grafana shows the dashboard from Git');

  const empty = [];
  let panels = 0;
  for (const panel of saved.panels.filter((candidate) => candidate.targets)) {
    const results = await Promise.all(panel.targets.map((target) => query(target.expr)));
    if (!results.flat().length) empty.push(panel.title);
    panels += 1;
  }
  console.log(`ok   the queries of all ${panels} panels work${empty.length ? ` (no data now: ${empty.join(', ')})` : ''}`);

  const rules = await fetch(`${url}/api/datasources/proxy/uid/prometheus/api/v1/rules`).then((reply) => reply.json());
  const names = rules.data.groups.flatMap((group) => group.rules.map((rule) => rule.name));
  for (const name of ['ReferralWorkerMissing', 'IntakeFailing']) if (!names.includes(name)) fail(`alert ${name} is not loaded`);
  console.log('ok   the alerts are loaded');

  const change = await fetch(`${url}/api/dashboards/db`, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ dashboard: { title: 'test' } }),
  });
  if (change.ok) fail('a visitor can save a dashboard');
  console.log(`ok   a visitor cannot change anything (${change.status})`);
}
main().catch((error) => fail(error.stack));
JS
