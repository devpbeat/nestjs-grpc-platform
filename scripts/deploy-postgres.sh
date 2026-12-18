#!/usr/bin/env bash
# Creates a Postgres cluster in ENVIRONMENT (dev by default), installing the operator if needed.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/environment.sh

./scripts/install-postgres-operator.sh
"${kubectl[@]}" apply -f platform/postgres/cluster.yaml
"${kubectl[@]}" wait --for=condition=Ready cluster/postgres --timeout=300s
"${kubectl[@]}" apply -f platform/postgres/pipeline-database.yaml
"${kubectl[@]}" wait --for=jsonpath='{.status.applied}'=true database/pipeline --timeout=60s
