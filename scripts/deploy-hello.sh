#!/usr/bin/env bash
# Deploys the hello service to ENVIRONMENT (dev by default).
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/environment.sh

# The token is generated once and lives only in the cluster.
if ! "${kubectl[@]}" get secret hello >/dev/null 2>&1; then
  openssl rand -hex 24 | tr -d '\n' |
    "${kubectl[@]}" create secret generic hello --from-file=API_TOKEN=/dev/stdin
fi
./scripts/deploy-service.sh hello services/hello
