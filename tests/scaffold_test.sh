#!/usr/bin/env bash
# Creates a service in a copy of the repository and runs on it, unchanged, every check that CI runs.
set -euo pipefail
cd "$(dirname "$0")/.."

name=scaffoldtest
work="$(mktemp -d)"
container=""
cleanup() {
  [ -z "$container" ] || docker rm --force "$container" >/dev/null
  docker images --quiet "paved-road/$name" | sort -u | xargs docker rmi --force >/dev/null 2>&1 || true
  chmod u+w "$work/repo/db" 2>/dev/null || true
  rm -rf "$work"
}
trap cleanup EXIT
fail() { echo "FAIL $1" >&2; exit 1; }

# Includes changes that are not committed yet. The copy is its own origin/main for the comparisons.
mkdir "$work/repo"
git ls-files --cached --others --exclude-standard |
  while IFS= read -r file; do if [ -e "$file" ]; then echo "$file"; fi; done |
  tar -c -T - | tar -x -C "$work/repo"
cd "$work/repo"
commit() {
  git add --all
  git -c user.name=test -c user.email=test@example.com -c commit.gpgsign=false commit --quiet --message "$1"
}
git init --quiet
commit "before"
git update-ref refs/remotes/origin/main HEAD

new_service() { make --no-print-directory new-service name="$1"; }
files() { find . -path ./.git -prune -o -print | sort; }
before="$(files)"
rejects() {
  local reason="$1" expected="$2" candidate="$3" output
  if output="$(new_service "$candidate" 2>&1)"; then fail "$reason was accepted: $candidate"; fi
  [[ "$output" == *"$expected"* ]] || fail "$reason: $output"
  [ "$(files)" = "$before" ] || fail "$reason left files behind"
  echo "ok   rejected: $reason"
}
rejects "no name" "a name is required" ""
rejects "uppercase letters" "lowercase letters" "Notifier"
rejects "a digit first" "starts with a letter" "1notifier"
rejects "a dash" "lowercase letters" "my-service"
rejects "an underscore" "lowercase letters" "my_service"
rejects "a path" "lowercase letters" "../notifier"
rejects "shell code" "lowercase letters" 'x"; touch injected; "'
rejects "a long name" "2 to 25" "abcdefghijklmnopqrstuvwxyz"
rejects "a system database" "reserved" "postgres"
rejects "a Protobuf root package" "reserved" "google"
rejects "a Node.js module" "reserved" "stream"
rejects "an existing folder" "services/hello already exists" "hello"
rejects "an existing contract" "proto/referrals/router already exists" "router"
rejects "an existing database" "db/pipeline already exists" "pipeline"

mkdir services/billing-go && cp -R services/hello/deploy services/billing-go/
sed -i.bak 's|paved-road/hello|paved-road/billing|' services/billing-go/deploy/values.yaml
before="$(files)"
rejects "the name of a service in another folder" "services/billing-go/deploy/values.yaml already uses" "billing"
rm -r services/billing-go
before="$(files)"

# db/ is the last folder to be filled, so by then the others have been written.
chmod a-w db
rejects "a folder that cannot be written" "permission denied" "$name"
chmod u+w db

new_service "$name" >/dev/null
before="$(files)"
rejects "the same name twice" "already exists" "$name"
if grep -rniE '__name__' "services/$name" "proto/referrals/$name" "db/$name"; then fail "a placeholder was not replaced"; fi
diff <(grep '^FROM' services/intake-nest/Dockerfile) <(grep '^FROM' "services/$name/Dockerfile") ||
  fail "the template uses other base images than intake"
echo "ok   the service was created with the same base images as intake"

commit "after"
make --no-print-directory test contracts migrations generate >"$work/log" 2>&1 || { cat "$work/log" >&2; fail "the checks of CI"; }
# Proves that the checks found the new service without being told about it.
for line in "== services/$name" "migrations of db/$name render for preview" "== db/$name" "1 new migration(s) passed the lint"; do
  grep -qF "$line" "$work/log" || fail "the checks did not include: $line"
done
git diff --exit-code && [ -z "$(git status --porcelain)" ] || fail "the generated code is not up to date"
echo "ok   tests, contracts, migrations, chart and generated code pass unchanged"

# The longest name, full of digits, is the hardest one for linters and code generators.
longest=a1b2c3d4e5f6g7h8i9j0k1l2m
new_service "$longest" >/dev/null
commit "longest"
cp -R "services/$name/node_modules" "services/$longest/"
buf lint proto
./scripts/generate.sh
git diff --exit-code || fail "the generated code of the longest name is not up to date"
(cd "services/$longest" && npm test >"$work/log" 2>&1) || { cat "$work/log" >&2; fail "the tests of the longest name"; }
echo "ok   the longest name works too"

# Builds the real image. Nothing is deployed: kind and helm do nothing here.
mkdir "$work/bin"
for tool in kind helm; do printf '#!/bin/sh\n' >"$work/bin/$tool"; chmod +x "$work/bin/$tool"; done
PATH="$work/bin:$PATH" ./scripts/deploy-service.sh "$name" "services/$name" >/dev/null
image="$(docker images --format '{{.Repository}}:{{.Tag}}' "paved-road/$name" | head -1)"
container="$(docker run --detach --read-only --cap-drop ALL --memory 256m "$image")"
for _ in $(seq 60); do
  if docker logs "$container" 2>&1 | grep -q "listening on"; then break; fi
  sleep 0.5
done
docker exec "$container" node -e 'fetch("http://127.0.0.1:9464/metrics").then((reply) => process.exit(reply.ok ? 0 : 1))' ||
  { docker logs "$container" >&2; fail "the image does not serve metrics"; }
docker stop --time 10 "$container" >/dev/null
code="$(docker inspect --format '{{.State.ExitCode}}' "$container")"
[ "$code" = 0 ] || fail "the service did not stop cleanly: exit code $code"
echo "ok   the image starts, serves metrics and stops cleanly"
