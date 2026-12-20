#!/usr/bin/env bash
# Checks that Argo CD runs what Git says, undoes manual changes, and can be paused.
# Run `make argocd` first. It scales the router for a few seconds.
set -euo pipefail
cd "$(dirname "$0")/.."

kubectl=(kubectl --context "kind-${KIND_CLUSTER_NAME:-paved-road}")
fail() { echo "FAIL $1" >&2; exit 1; }
trap 'make --no-print-directory resume >/dev/null' EXIT

applications() {
  "${kubectl[@]}" -n argocd get applications \
    -o jsonpath='{range .items[*]}{.metadata.name} {.status.sync.status} {.status.health.status}{"\n"}{end}'
}
make --no-print-directory resume >/dev/null
waiting="everything"
for _ in $(seq 150); do
  waiting="$(applications | grep -v ' Synced Healthy$' || true)"
  [ -n "$waiting" ] || break
  sleep 2
done
[ -z "$waiting" ] || fail "not in sync with Git: $waiting"
expected="$(helm template applications platform/argocd/apps | grep -c '^kind: Application$')"
[ "$(applications | wc -l)" -eq $((expected + 1)) ] || fail "expected the root application and $expected others"
echo "ok   the root application and its $expected applications match Git and are healthy"

replicas() { "${kubectl[@]}" -n dev get deployment router -o jsonpath='{.spec.replicas}'; }
scale() { "${kubectl[@]}" -n dev scale deployment router --replicas="$1" >/dev/null; }
wait_for_replicas() {
  for _ in $(seq 60); do
    [ "$(replicas)" != "$1" ] || return 0
    sleep 1
  done
  return 1
}
wanted="$(replicas)"

scale $((wanted + 1))
wait_for_replicas "$wanted" || fail "a manual change was not reverted"
echo "ok   a manual change is reverted"

make --no-print-directory pause APP=router >/dev/null
scale $((wanted + 1))
sleep 10
[ "$(replicas)" = $((wanted + 1)) ] || fail "a paused application was changed"
echo "ok   a paused application is left alone"

make --no-print-directory resume >/dev/null
wait_for_replicas "$wanted" || fail "resuming did not restore the version in Git"
echo "ok   resuming restores the version in Git"
