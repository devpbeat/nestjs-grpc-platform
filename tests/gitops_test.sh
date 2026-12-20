#!/usr/bin/env bash
# Checks the Argo CD applications without a cluster: paths, order and chart versions.
set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "FAIL $1" >&2; exit 1; }
helm lint platform/argocd/apps --strict --quiet
output="$(helm template applications platform/argocd/apps)"

# A wrong path would only show up after the merge, as an error in Argo CD.
paths="$(sed -nE 's/^ +path: //p; s/^ +- \$git\///p; s/^ +- \/(.*\/values\.yaml)$/\1/p' <<<"$output")"
[ -n "$paths" ] || fail "no paths found"
while read -r path; do [ -e "$path" ] || fail "missing path: $path"; done <<<"$paths"
echo "ok   every application points at files that exist"

# make new-service and Argo CD must agree on the name, or the service would be deployed twice.
services="$(./scripts/images.sh list)"
while read -r name folder; do
  grep -qx "$name $folder" <<<"$services" || fail "the service in $folder is not called $name"
done < <(sed -nE 's/^  - \{ name: ([^,]+), folder: ([^ ,]+),.*/\1 \2/p' platform/argocd/apps/values.yaml)
echo "ok   services have the same name as in make commands"

wave() { awk -v name="  name: $1" '$0 == name { found = 1 } found && /sync-wave/ { gsub(/"/, ""); print $2; exit }' <<<"$output"; }
before() { [ "$(wave "$1")" -lt "$(wave "$2")" ] || fail "$1 must come before $2"; }
before postgres pipeline-migrations
before temporal-postgres temporal
before atlas-operator pipeline-migrations
before pipeline-migrations referral-worker
before temporal referral-worker
before monitoring monitoring-config
before referral-worker intake
before router intake
echo "ok   databases, migrations, worker and intake start in that order"

[[ "$output" != *"resources-finalizer"* ]] || fail "deleting an application would delete what it manages"
echo "ok   deleting an application deletes nothing else"

# The scripts and Argo CD install the same charts, so an upgrade has to change both.
version() { awk -v name="name: $1," 'index($0, name) { sub(/.*version: /, ""); sub(/ .*/, ""); print }' platform/argocd/apps/values.yaml; }
for pair in temporal:deploy-temporal kube-prometheus-stack:deploy-monitoring atlas-operator:install-atlas-operator; do
  chart="${pair%%:*}"
  grep -Fq -- "$(version "$chart")" "scripts/${pair#*:}.sh" || fail "scripts/${pair#*:}.sh installs another version of $chart"
done
echo "ok   Argo CD and the scripts install the same chart versions"
