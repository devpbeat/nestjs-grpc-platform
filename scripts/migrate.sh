#!/usr/bin/env bash
# Hands the pipeline migrations to the Atlas operator in ENVIRONMENT (dev by default) and waits.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/environment.sh

"${kubectl[@]}" apply -k "db/pipeline/k8s/overlays/$environment"
if ! "${kubectl[@]}" wait --for=condition=Ready atlasmigration/pipeline --timeout=90s >/dev/null 2>&1; then
  echo "The migration failed:" >&2
  "${kubectl[@]}" get atlasmigration pipeline \
    -o jsonpath='{.status.conditions[?(@.type=="Ready")].message}{"\n"}' >&2
  exit 1
fi
version="$("${kubectl[@]}" get atlasmigration pipeline -o jsonpath='{.status.lastAppliedVersion}')"
echo "The pipeline schema is at version $version"
