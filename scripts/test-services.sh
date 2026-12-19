#!/usr/bin/env bash
# Runs the unit tests of the worker and of every folder in services/.
set -euo pipefail
cd "$(dirname "$0")/.."

for folder in workflows services/*; do
  echo "== $folder"
  if [ -f "$folder/package.json" ]; then
    (cd "$folder" && npm ci --silent && npm test)
  elif [ -f "$folder/go.mod" ]; then
    (cd "$folder" && go vet ./... && go test ./...)
  else
    echo "No package.json or go.mod in $folder" >&2
    exit 1
  fi
done
