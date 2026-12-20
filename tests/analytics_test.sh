#!/usr/bin/env bash
# Checks the aggregates, the dashboard and what an anonymous visitor can do with its data source.
# Run `make worker` and `make analytics` first, and stop `make demo`: the test compares counts.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/environment.sh

port="${GRAFANA_TEST_PORT:-13001}"
url="http://127.0.0.1:$port"
kubectl --context "kind-${KIND_CLUSTER_NAME:-paved-road}" -n monitoring \
  port-forward service/monitoring-grafana "$port:80" >/dev/null 2>&1 &
forward=$!
trap 'kill "$forward" 2>/dev/null || true' EXIT
fail() { echo "FAIL $1" >&2; exit 1; }

curl -fsS --retry 40 --retry-delay 1 --retry-all-errors "$url/api/health" >/dev/null 2>&1 || fail "Grafana does not answer"

total() {
  "${kubectl[@]}" exec postgres-1 -c postgres -- psql -d pipeline -qtAc \
    "SELECT referrals, notified FROM analytics_by_body_site WHERE body_site IS NULL"
}
report="analytics-$(date +%s)-$$"
submit() { "${kubectl[@]}" exec deployment/referral-worker -- node dist/submit.js "$report" 2>&1; }
before="$(total)"
before="${before:-0|0}"
submit >/dev/null || fail "the report was not processed"
after="$(total)"
[ "$after" = "$((${before%|*} + 1))|$((${before#*|} + 1))" ] || fail "expected one more than $before, got $after"
echo "ok   a finished report adds one referral with a known time ($before -> $after)"
submit >/dev/null && fail "the same report ran twice"
[ "$(total)" = "$after" ] || fail "sending a report again changed the numbers"
echo "ok   sending it again changes nothing"

# The requests below use no password, like a visitor of the dashboard.
node - "$url" "pipeline-$environment" <<'JS'
const { readFileSync } = require('node:fs');
const [url, uid] = process.argv.slice(2);
const fail = (message) => { console.error(`FAIL ${message}`); process.exit(1); };

async function query(rawSql) {
  const response = await fetch(`${url}/api/ds/query`, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ from: 'now-1h', to: 'now', queries: [{ refId: 'A', datasource: { uid }, rawSql, format: 'table' }] }),
  });
  const reply = await response.json().catch(() => ({}));
  const result = reply.results?.A;
  return { error: result?.error ?? (result ? undefined : JSON.stringify(reply)), values: result?.frames?.[0]?.data?.values ?? [] };
}

async function rejects(name, expected, sql) {
  const { error } = await query(sql);
  if (!error) fail(`a visitor can do this: ${name}`);
  // Another error, such as a typo in the statement, would prove nothing.
  if (!expected.test(error)) fail(`${name}: unexpected error: ${error}`);
  console.log(`ok   rejected: ${name}`);
}

async function main() {
  const saved = JSON.parse(readFileSync('platform/monitoring/dashboards/referral-analytics.json', 'utf8'));
  const live = await fetch(`${url}/api/dashboards/uid/${saved.uid}`).then((reply) => reply.json());
  const titles = (dashboard) => JSON.stringify(dashboard?.panels?.map((panel) => panel.title));
  if (titles(live.dashboard) !== titles(saved)) fail('Grafana shows a different dashboard than Git');
  // Grafana needs a moment to load a new data source.
  for (let attempt = 0; attempt < 30 && (await query('SELECT 1')).error; attempt += 1)
    await new Promise((resolve) => setTimeout(resolve, 1000));
  for (const panel of saved.panels) {
    const { error, values } = await query(panel.targets[0].rawSql);
    if (error) fail(`panel "${panel.title}": ${error}`);
    if (!values[0]?.length) fail(`panel "${panel.title}" has no data`);
  }
  console.log(`ok   Grafana shows the dashboard from Git and all ${saved.panels.length} panels have data`);

  const denied = /permission denied|must be owner/;
  await rejects('reading single referrals', denied, 'SELECT * FROM referrals');
  await rejects('reading the migration history', denied, 'SELECT * FROM atlas_schema_revisions.atlas_schema_revisions');
  await rejects('reading a file on the server', denied, "SELECT pg_read_file('/etc/passwd')");
  await rejects('running a program', denied, "COPY (SELECT 1) TO PROGRAM 'true'");
  await rejects('inserting a row', denied, "INSERT INTO referrals (report_id) VALUES ('x')");
  await rejects('deleting rows', denied, 'DELETE FROM referrals');
  await rejects('dropping the view', denied, 'DROP VIEW analytics_by_body_site');
  await rejects('creating a table', denied, 'CREATE TABLE test (id int)');
  await rejects('creating a temporary table', denied, 'CREATE TEMP TABLE test (id int)');
  await rejects('storing a large object', denied, "SELECT lo_from_bytea(0, 'x')");
  await rejects('connecting to another database', denied, 'CREATE EXTENSION dblink');
  await rejects('raising the disk limit', denied, "SET temp_file_limit = '10GB'");
  await rejects('a query longer than 5 seconds', /statement timeout|57014/, 'SELECT pg_sleep(20)');
  // Visitors do see the address and the user name, but Grafana only says that a password is set.
  const settings = await fetch(`${url}/api/datasources/uid/${uid}`).then((reply) => reply.json());
  if (settings.secureJsonFields?.password !== true || settings.secureJsonData || settings.password)
    fail(`unexpected data source settings: ${Object.keys(settings)}`);
  console.log('ok   Grafana does not show the password');
}
main().catch((error) => fail(error.stack));
JS

# Even with the password, the role only gets into one database.
connect() {
  "${kubectl[@]}" get secret postgres-analytics-reader -o jsonpath='{.data.password}' | base64 --decode |
    "${kubectl[@]}" exec -i postgres-1 -c postgres -- bash -c 'PGPASSWORD="$(cat)" \
      psql "host=127.0.0.1 user=analytics_reader dbname=$1 sslmode=require" -qtAc "SELECT 1"' _ "$1" 2>&1
}
[ "$(connect pipeline)" = 1 ] || fail "the role cannot open the pipeline database"
for database in app postgres template1; do
  if output="$(connect "$database")"; then fail "the role can open the database $database"; fi
  [[ "$output" == *"permission denied for database"* ]] || fail "unexpected error for $database: $output"
done
echo "ok   rejected: opening the databases app, postgres and template1"
