# Sourced. Runs a pinned Atlas Community Edition next to a temporary, empty Postgres.
# The official build needs a paid plan for `migrate lint`. The Community Edition does not.
ATLAS_IMAGE="arigaio/atlas:1.4.6-community@sha256:bc28ad5ace33f8701e77fb750c26354da37ddd4163342a5ee620834f62022406"
ATLAS_DEV_POSTGRES="postgres:18-alpine@sha256:8b91ad9fee480dd9c050dd82285299bd6922db2a7cf19afb00fdb936ec561ce5"

start_dev_database() {
  dev_database="$(docker run --rm --detach -e POSTGRES_PASSWORD=dev -e POSTGRES_DB=dev "$ATLAS_DEV_POSTGRES")"
  for _ in $(seq 60); do
    # -h: the server used during setup only listens on a socket, so this waits for the real one.
    docker exec "$dev_database" pg_isready -q -h 127.0.0.1 -d dev && return 0
    sleep 0.5
  done
  echo "The temporary Postgres did not start" >&2
  return 1
}

stop_dev_database() { [ -z "${dev_database:-}" ] || docker stop --time 0 "$dev_database" >/dev/null; }

# Usage: reject_silent_guards <files...>
# IF EXISTS hides a wrong name: the migration succeeds without doing anything, and Atlas accepts it.
reject_silent_guards() {
  local found
  # Comments are removed first, because they may explain the rule.
  found="$(for file in "$@"; do
    sed 's/--.*//' "$file" | grep -inE 'if[[:space:]]+(not[[:space:]]+)?exists' | sed "s|^|$(basename "$file"):|"
  done)" || true
  [ -z "$found" ] && return 0
  printf 'Remove IF EXISTS or IF NOT EXISTS. A migration must fail if the schema is not as expected:\n%s\n' \
    "$found" >&2
  return 1
}

# Usage: atlas <folder with atlas.hcl> <arguments>
atlas() {
  local folder="$1"
  shift
  docker run --rm --network "container:$dev_database" --user "$(id -u):$(id -g)" \
    -e ATLAS_DEV_URL="postgres://postgres:dev@127.0.0.1:5432/dev?sslmode=disable&search_path=public" \
    -v "$folder:/work" -w /work "$ATLAS_IMAGE" "$@"
}
