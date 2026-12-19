#!/usr/bin/env bash
# Regenerates the code of every service that has a buf.gen.yaml.
set -euo pipefail
cd "$(dirname "$0")/.."

for config in services/*/buf.gen.yaml; do
  folder="$(dirname "$config")"
  # The TypeScript generator is a development dependency of the service.
  if [ -f "$folder/package.json" ] && [ ! -d "$folder/node_modules" ]; then
    (cd "$folder" && npm ci --silent)
  fi
  buf generate --template "$config"
done
