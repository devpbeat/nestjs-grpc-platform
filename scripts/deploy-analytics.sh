#!/usr/bin/env bash
# Gives Grafana read-only access to the pipeline's aggregates in ENVIRONMENT (dev by default).
# Run `make postgres` and `make monitoring` first.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/environment.sh

./scripts/migrate.sh
"${kubectl[@]}" apply -f platform/postgres/analytics-role.yaml
"${kubectl[@]}" wait --for=jsonpath='{.status.applied}'=true databaserole/analytics-reader --timeout=60s >/dev/null
"${kubectl[@]}" exec -i postgres-1 -c postgres -- \
  psql -d pipeline -q -v ON_ERROR_STOP=1 --single-transaction <platform/postgres/analytics-access.sql

# A Pod can only use Secrets from its own namespace, so Grafana gets its own copy of the password.
# Grafana loads every Secret that has this label. The values go through pipes, never into arguments.
"${kubectl[@]}" get secret postgres-analytics-reader -o json |
  node -e '
    const { data } = JSON.parse(require("node:fs").readFileSync(0, "utf8"));
    const environment = process.argv[1];
    const datasource = {
      name: `Pipeline (${environment})`,
      uid: `pipeline-${environment}`,
      type: "grafana-postgresql-datasource",
      access: "proxy",
      url: `postgres-rw.${environment}:5432`,
      user: "analytics_reader",
      // Fewer than the limit of the role, so a Grafana restart finds a free connection.
      jsonData: { database: "pipeline", sslmode: "require", maxOpenConns: 2, maxIdleConns: 1, connMaxLifetime: 300 },
      secureJsonData: { password: Buffer.from(data.password, "base64").toString() },
    };
    console.log(JSON.stringify({
      apiVersion: "v1",
      kind: "Secret",
      metadata: { name: `grafana-pipeline-${environment}`, labels: { grafana_datasource: "1" } },
      stringData: { [`pipeline-${environment}.yaml`]: JSON.stringify({ apiVersion: 1, datasources: [datasource] }) },
    }));
  ' "$environment" |
  kubectl --context "kind-${KIND_CLUSTER_NAME:-paved-road}" --namespace monitoring apply --server-side -f - >/dev/null
echo "Grafana can read the aggregates of $environment. Open them with: make grafana"
