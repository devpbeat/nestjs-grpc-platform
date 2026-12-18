#!/usr/bin/env bash
# Generates synthetic patients as FHIR bundles with a pinned Synthea release.
# The same seed and population always produce the same bundles.
set -euo pipefail

data_dir="$(cd "$(dirname "$0")" && pwd)"
version="v4.0.0"
checksum="ed43c20ad40ba5c3bc724503a5af032715fe3c491620b766148e7c2361e6ecc1"
jar="$data_dir/.cache/synthea-$version.jar"

population="${SYNTHEA_POPULATION:-200}"
seed="${SYNTHEA_SEED:-42}"
output_dir="${SYNTHEA_OUTPUT_DIR:-$data_dir/output}"
# Fixed dates keep ages and histories stable no matter when the script runs.
reference_date="20260101"

java_bin="java"
if [ -n "${JAVA_HOME:-}" ]; then java_bin="$JAVA_HOME/bin/java"; fi
# macOS ships a java stub that exists but fails, so run it instead of looking for it.
if ! "$java_bin" -version >/dev/null 2>&1; then
  echo "Java 17 or newer is required. Install it, or set JAVA_HOME." >&2
  exit 1
fi

verify() { echo "$checksum  $1" | shasum -a 256 -c - >/dev/null 2>&1; }

if [ ! -f "$jar" ] || ! verify "$jar"; then
  echo "Downloading Synthea $version (about 200 MB)"
  mkdir -p "$(dirname "$jar")"
  curl -fsSL -o "$jar.part" \
    "https://github.com/synthetichealth/synthea/releases/download/$version/synthea-with-dependencies.jar"
  if ! verify "$jar.part"; then
    rm -f "$jar.part"
    echo "Synthea checksum does not match. Nothing was generated." >&2
    exit 1
  fi
  mv "$jar.part" "$jar"
fi

mkdir -p "$output_dir"
# Remove bundles from an earlier run so two populations never mix.
rm -rf "$output_dir/fhir"

log="$output_dir/synthea.log"
if ! (cd "$output_dir" && "$java_bin" -jar "$jar" \
  -s "$seed" -cs "$seed" -r "$reference_date" -e "$reference_date" -p "$population" \
  --exporter.baseDirectory="$output_dir" >"$log" 2>&1); then
  tail -20 "$log" >&2
  echo "Synthea failed. Full log: $log" >&2
  exit 1
fi

count="$(find "$output_dir/fhir" -name '*.json' ! -name 'hospitalInformation*' ! -name 'practitionerInformation*' | wc -l | tr -d ' ')"
echo "Generated $count patient bundles in $output_dir/fhir"
