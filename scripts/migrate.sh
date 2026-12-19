#!/usr/bin/env bash
# Hands the migrations of a database to the Atlas operator in ENVIRONMENT (dev by default) and waits.
# Usage: migrate.sh [folder in db/]   (default: pipeline)
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/environment.sh
database="${1:-pipeline}"

"${kubectl[@]}" apply -k "db/$database/k8s/overlays/$environment"
if ! "${kubectl[@]}" wait --for=condition=Ready "atlasmigration/$database" --timeout=90s >/dev/null 2>&1; then
  echo "The migration failed:" >&2
  "${kubectl[@]}" get atlasmigration "$database" \
    -o jsonpath='{.status.conditions[?(@.type=="Ready")].message}{"\n"}' >&2
  exit 1
fi
version="$("${kubectl[@]}" get atlasmigration "$database" -o jsonpath='{.status.lastAppliedVersion}')"
echo "The $database schema is at version $version"
