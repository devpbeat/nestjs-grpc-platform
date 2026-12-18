#!/usr/bin/env bash
# Applies the pipeline migrations in ENVIRONMENT (dev by default), as a Job inside the cluster.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/environment.sh
source scripts/atlas.sh

"${kubectl[@]}" create configmap pipeline-migrations --dry-run=client -o yaml \
  --from-file=db/pipeline/atlas.hcl --from-file=db/pipeline/migrations | "${kubectl[@]}" apply -f - >/dev/null
"${kubectl[@]}" delete job pipeline-migrate --ignore-not-found >/dev/null
sed "s|ATLAS_IMAGE|$ATLAS_IMAGE|" db/pipeline/migrate-job.yaml | "${kubectl[@]}" apply -f - >/dev/null

for _ in $(seq 120); do
  status="$("${kubectl[@]}" get job pipeline-migrate -o jsonpath='{.status.conditions[?(@.status=="True")].type}')"
  case "$status" in
    *Complete*) "${kubectl[@]}" logs job/pipeline-migrate; exit 0 ;;
    *Failed*)
      echo "The migration failed:" >&2
      "${kubectl[@]}" logs job/pipeline-migrate >&2 || true
      # Explains a container that could not start, which leaves no logs.
      "${kubectl[@]}" get pods -l job-name=pipeline-migrate \
        -o jsonpath='{.items[*].status.containerStatuses[*].state.terminated.message}{"\n"}' >&2
      exit 1
      ;;
  esac
  sleep 1
done
echo "The migration Job did not finish" >&2
exit 1
