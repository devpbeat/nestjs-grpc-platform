#!/usr/bin/env bash
# Deploys any service by name to ENVIRONMENT (dev by default), after its migrations.
# Usage: deploy.sh <name>
set -euo pipefail
cd "$(dirname "$0")/.."

name="${1:-}"
[[ "$name" =~ ^[a-z][a-z0-9-]*$ ]] || { echo "Usage: make deploy name=<service>" >&2; exit 2; }
values="$(grep -lE "^ *repository: paved-road/$name\$" services/*/deploy/values.yaml || true)"
[ -n "$values" ] || { echo "No service in services/ uses the image paved-road/$name" >&2; exit 1; }

if [ -d "db/$name" ]; then ./scripts/migrate.sh "$name"; fi
./scripts/deploy-service.sh "$name" "${values%/deploy/values.yaml}"
