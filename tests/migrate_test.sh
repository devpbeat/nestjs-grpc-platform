#!/usr/bin/env bash
# Breaks a migration on a throwaway database, reads the error from the cluster and recovers.
# Run `make postgres` first.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/environment.sh
source scripts/atlas.sh

name="migrate-test"
database="migrate_test"
broken="29990101000000_add_source.sql"
work="$(mktemp -d)"
cleanup() {
  stop_dev_database
  rm -rf "$work"
  "${kubectl[@]}" delete atlasmigration,configmap,databases.postgresql.cnpg.io -l paved-road/test=migrate \
    --ignore-not-found >/dev/null
}
trap cleanup EXIT

sql() { "${kubectl[@]}" exec postgres-1 -c postgres -- psql -d "$database" -v ON_ERROR_STOP=1 -qtAc "$1"; }
ready() { "${kubectl[@]}" get atlasmigration "$name" -o jsonpath="{.status.conditions[?(@.type=='Ready')].$1}"; }

# Publishes the migrations in $work under a new ConfigMap name, as Kustomize does.
publish() {
  atlas "$work/db" migrate hash --env ci
  "${kubectl[@]}" create configmap "$name-$1" --from-file="$work/db/migrations" >/dev/null
  "${kubectl[@]}" label configmap "$name-$1" paved-road/test=migrate >/dev/null
  "${kubectl[@]}" get atlasmigration pipeline -o json | node -e '
    const source = JSON.parse(require("fs").readFileSync(0));
    const [name, database, configMap] = process.argv.slice(1);
    source.metadata = { name, labels: { "paved-road/test": "migrate" } };
    source.spec.credentials.database = database;
    source.spec.dir.configMapRef.name = configMap;
    delete source.status;
    console.log(JSON.stringify(source));
  ' "$name" "$database" "$name-$1" | "${kubectl[@]}" apply -f - >/dev/null
}

start_dev_database
cp -R db/pipeline "$work/db"
rm "$work/db/migrations/kustomization.yaml"
"${kubectl[@]}" apply -f - >/dev/null <<YAML
apiVersion: postgresql.cnpg.io/v1
kind: Database
metadata:
  name: $name
  labels: {paved-road/test: migrate}
spec:
  cluster: {name: postgres}
  name: $database
  owner: app
  databaseReclaimPolicy: delete
YAML
"${kubectl[@]}" wait --for=jsonpath='{.status.applied}'=true "databases.postgresql.cnpg.io/$name" --timeout=60s >/dev/null

# The first statement is valid and the second is not.
printf '%s\n' "ALTER TABLE referrals ADD COLUMN source text;" "ALTER TABLE missing ADD COLUMN x int;" \
  >"$work/db/migrations/$broken"
publish broken
message=""
for _ in $(seq 90); do
  message="$(ready message)"
  [[ "$message" == *'relation "missing" does not exist'* ]] && break
  sleep 1
done
[[ "$message" == *'relation "missing" does not exist'* ]] || { echo "FAIL no clear error: $message" >&2; exit 1; }
[ "$(ready status)" = False ] || { echo "FAIL a broken migration is marked as ready" >&2; exit 1; }
echo "ok   the resource shows why the migration failed"

columns="SELECT count(*) FROM information_schema.columns WHERE table_name = 'referrals' AND column_name = 'source'"
[ "$(sql "$columns")" = 0 ] || { echo "FAIL half of the broken file was applied" >&2; exit 1; }
echo "ok   nothing from the broken file was applied"

echo "ALTER TABLE referrals ADD COLUMN source text;" >"$work/db/migrations/$broken"
publish fixed
"${kubectl[@]}" wait --for=condition=Ready "atlasmigration/$name" --timeout=90s >/dev/null
[ "$(sql "$columns")" = 1 ] || { echo "FAIL the corrected file was not applied" >&2; exit 1; }
echo "ok   the corrected file was applied"
