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
# Saved once: `make help | grep -q` would stop reading at the first match, make would get SIGPIPE,
# and pipefail would fail the check even though the target is listed.
help_text="$(make --no-print-directory help)"
help_lists() { grep -Eq "^ *$1 " <<<"$help_text"; }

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

migrations_are_listed() {
  diff <(cd "$1/migrations" && ls -- *.sql) \
    <(sed -n 's/^ *- \(.*\.sql\)$/\1/p' "$1/migrations/kustomization.yaml" | sort)
}
for database in db/*; do
  check "every migration of $database is listed for deployment" migrations_are_listed "$database"
  for environment in dev preview; do
    check "migrations of $database render for $environment" kubectl kustomize "$database/k8s/overlays/$environment"
  done
done

check "intake and the worker share tracing.ts" cmp services/intake-nest/src/tracing.ts workflows/src/tracing.ts
# The copies differ only in how they import @temporalio/proto, and in the comment that names the other copy.
same_codec() {
  cmp <(grep -v -e proto -e '^//' services/intake-nest/src/encryption.ts) \
    <(grep -v -e proto -e '^//' workflows/src/encryption.ts)
}
check "intake and the worker share the encryption codec" same_codec

for target in help all quickstart up down postgres hello jobs temporal temporal-ui encryption-key worker router intake referral review analytics deploy new-service demo-retry demo-failures previews previews-uninstall preview preview-delete previews-sync previews-demo data contracts generate migrations migrate promote argocd argocd-ui argocd-remove pause resume test test-argocd test-argocd-remove test-cluster test-hello test-postgres test-jobs test-temporal test-tracing test-analytics test-worker test-encryption test-review test-intake test-contracts test-migrations test-migrate test-scaffold test-data; do
  check "make help lists $target" help_lists "$target"
done

if [ "$failures" -gt 0 ]; then
  echo "$failures check(s) failed"
  exit 1
fi
echo "All checks passed"
