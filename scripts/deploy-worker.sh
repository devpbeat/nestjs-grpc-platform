#!/usr/bin/env bash
# Builds the Temporal worker, loads it into kind and deploys it to ENVIRONMENT (dev by default).
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/environment.sh

image="paved-road/referral-worker:dev"
docker build --quiet --tag "$image" workflows
kind load docker-image "$image" --name "${KIND_CLUSTER_NAME:-paved-road}"

# Create the table as the application user, so the worker owns it.
(echo 'SET ROLE app;' && cat db/pipeline/schema.sql) |
  "${kubectl[@]}" exec -i postgres-1 -c postgres -- psql -d app -v ON_ERROR_STOP=1 -q

"${kubectl[@]}" apply -k "workflows/k8s/overlays/$environment"
# The tag never changes, so restart the Pods to pick up the new image.
"${kubectl[@]}" rollout restart deployment/referral-worker
"${kubectl[@]}" rollout status deployment/referral-worker --timeout=180s
