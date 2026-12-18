#!/usr/bin/env bash
# Checks the repository layout, the ignore rules and the Makefile interface.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

failures=0

check() {
  local name="$1"
  shift
  if "$@" >/dev/null 2>&1; then
    echo "ok   $name"
  else
    echo "FAIL $name"
    failures=$((failures + 1))
  fi
}

is_ignored() { git check-ignore -q --no-index "$1"; }
is_not_ignored() { ! is_ignored "$1"; }
help_lists() { make --no-print-directory help | grep -Eq "^ *$1 "; }

for dir in proto services workflows db platform/kind platform/charts \
  platform/argocd platform/diverge templates data docs/adr; do
  check "directory $dir" test -d "$dir"
done

for path in .env .env.local data/output/patient.json data/.cache/synthea.jar node_modules/x; do
  check "ignored $path" is_ignored "$path"
done

for path in .env.example data/generate.sh; do
  check "not ignored $path" is_not_ignored "$path"
done

overlay_has() { kubectl kustomize "services/hello/k8s/overlays/$1" | grep -Eq "$2"; }
for environment in dev preview; do
  check "overlay $environment sets its namespace" overlay_has "$environment" "^  namespace: $environment$"
done
check "overlay dev keeps 2 replicas" overlay_has dev "^  replicas: 2$"
check "overlay preview uses 1 replica" overlay_has preview "^  replicas: 1$"
check "overlay preview changes the greeting" overlay_has preview "GREETING: Hello from a preview"
check "config name has a content hash" overlay_has dev "name: hello-[a-z0-9]{10}$"

migrations_are_listed() {
  diff <(cd db/pipeline/migrations && ls -- *.sql) \
    <(sed -n 's/^ *- \(.*\.sql\)$/\1/p' db/pipeline/migrations/kustomization.yaml | sort)
}
check "every migration is listed for deployment" migrations_are_listed
for environment in dev preview; do
  check "migrations render for $environment" kubectl kustomize "db/pipeline/k8s/overlays/$environment"
done

for target in help up down postgres hello jobs temporal temporal-ui worker router intake referral review demo-retry demo-failures data contracts generate migrations migrate test test-cluster test-hello test-postgres test-jobs test-temporal test-worker test-review test-intake test-contracts test-migrations test-migrate test-data; do
  check "make help lists $target" help_lists "$target"
done

if [ "$failures" -gt 0 ]; then
  echo "$failures check(s) failed"
  exit 1
fi
echo "All checks passed"
