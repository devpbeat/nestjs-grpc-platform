#!/usr/bin/env bash
# Generates two small populations and checks that they match.
set -euo pipefail
cd "$(dirname "$0")/.."

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

if JAVA_HOME="$work/missing" ./data/generate.sh >/dev/null 2>"$work/error"; then
  echo "FAIL the script ran without Java"
  exit 1
fi
grep -q "Java 17 or newer is required" "$work/error"
echo "ok   missing Java gives a clear error"

for run in a b; do
  SYNTHEA_POPULATION=3 SYNTHEA_OUTPUT_DIR="$work/$run" ./data/generate.sh >/dev/null
done
diff -r "$work/a/fhir" "$work/b/fhir"
echo "ok   the same seed gives the same bundles"

for bundle in "$work"/a/fhir/*.json; do
  grep -q '"resourceType": "Bundle"' "$bundle"
done
echo "ok   every file is a FHIR bundle"
