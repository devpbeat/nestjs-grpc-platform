# Sourced by preview.sh after environment.sh. Gives a preview its own schema in the dev database.
# $LABEL marks everything that belongs to a preview.

# "pr-7" becomes "preview_pr_7", because SQL names have no dashes.
schema_of() { echo "preview_${1//-/_}"; }

# Runs SQL from standard input as the administrator of the dev database.
sql() { "${kubectl[@]}" exec -i postgres-1 -c postgres -- psql -d pipeline -v ON_ERROR_STOP=1 -qtA; }

# Usage: create_database <preview> <clone>. Gives the preview a schema and applies its migrations.
create_database() {
  local preview="$1" migrations="$2/db/pipeline/migrations" schema secret="$1-database" password name
  schema="$(schema_of "$preview")"
  # An update keeps the password, because the running worker uses it.
  if ! "${kubectl[@]}" get secret "$secret" >/dev/null 2>&1; then
    password="$(openssl rand -hex 24)"
    "${kubectl[@]}" apply -f - >/dev/null <<YAML
apiVersion: v1
kind: Secret
metadata:
  name: $secret
  labels: {$LABEL: $preview}
stringData:
  password: $password
  DATABASE_URL: postgresql://$schema:$password@postgres-rw:5432/pipeline
YAML
  fi
  password="$("${kubectl[@]}" get secret "$secret" -o go-template='{{.data.password | base64decode}}')"
  # The user owns its schema and has no rights on the tables of dev, so a wrong migration cannot reach them.
  sql <<SQL
SELECT 'CREATE ROLE $schema LOGIN' WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = '$schema') \gexec
ALTER ROLE $schema PASSWORD '$password';
ALTER ROLE $schema IN DATABASE pipeline SET search_path = $schema;
-- The Postgres operator closes a database to everyone except its owner.
GRANT CONNECT ON DATABASE pipeline TO $schema;
SELECT 'CREATE SCHEMA $schema AUTHORIZATION $schema'
  WHERE NOT EXISTS (SELECT FROM pg_namespace WHERE nspname = '$schema') \gexec
SQL

  # The name changes with the content, so waiting below cannot return for an older version.
  name="$preview-migrations-$(cat "$migrations"/*.sql "$migrations/atlas.sum" | shasum | cut -c1-10)"
  "${kubectl[@]}" create configmap "$name" --from-file="$migrations" --dry-run=client -o yaml |
    "${kubectl[@]}" label --local -f - "$LABEL=$preview" -o yaml | "${kubectl[@]}" apply -f - >/dev/null
  "${kubectl[@]}" apply -f - >/dev/null <<YAML
apiVersion: db.atlasgo.io/v1alpha1
kind: AtlasMigration
metadata:
  name: $preview
  labels: {$LABEL: $preview}
spec:
  # Only needed to check new migrations, which CI does.
  prewarmDevDB: false
  credentials:
    scheme: postgres
    host: postgres-rw.dev
    port: 5432
    user: $schema
    passwordFrom: {secretKeyRef: {name: $secret, key: password}}
    database: pipeline
    parameters: {search_path: $schema}
  dir: {configMapRef: {name: $name}}
  # The history of dev is in a schema that this user cannot read.
  revisionsSchema: $schema
YAML
  if ! "${kubectl[@]}" wait --for=condition=Ready "atlasmigration/$preview" --timeout=90s >/dev/null 2>&1; then
    echo "The migrations of $preview failed, so its worker was not changed:" >&2
    "${kubectl[@]}" get atlasmigration "$preview" \
      -o jsonpath='{.status.conditions[?(@.type=="Ready")].message}{"\n"}' >&2
    return 1
  fi
}

drop_schema() {
  # The last check before data is deleted. It does not trust the callers.
  [[ "$1" =~ ^preview_pr_[1-9][0-9]{0,8}$ ]] || { echo "Refused to drop '$1'" >&2; return 1; }
  # Postgres keeps a user that still has a permission, so take that back first.
  sql <<SQL
SET client_min_messages = warning;
DROP SCHEMA IF EXISTS $1 CASCADE;
SELECT 'REVOKE ALL ON DATABASE pipeline FROM $1' WHERE EXISTS (SELECT FROM pg_roles WHERE rolname = '$1') \gexec
DROP ROLE IF EXISTS $1;
SQL
}
