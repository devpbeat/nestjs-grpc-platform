#!/usr/bin/env bash
# Checks that buf accepts a compatible change and rejects breaking ones.
set -euo pipefail
cd "$(dirname "$0")/.."

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
file="referrals/intake/v1/intake.proto"

# Applies a sed expression to a copy of the contracts and compares it with the original.
changed() {
  rm -rf "$work/proto"
  cp -R proto "$work/proto"
  sed "$1" "proto/$file" >"$work/proto/$file"
  if cmp -s "proto/$file" "$work/proto/$file"; then
    echo "FAIL the test change did not apply: $1" >&2
    exit 1
  fi
  buf breaking "$work/proto" --against proto
}
rejects() {
  local name="$1" expected="$2" expression="$3" output
  if output="$(changed "$expression" 2>&1)"; then
    echo "FAIL $name was accepted" >&2
    exit 1
  fi
  [[ "$output" == *"$expected"* ]] || { echo "FAIL $name: $output" >&2; exit 1; }
  echo "ok   rejected: $name"
}

changed 's|^  string text = 4;|&\n  // Added field.\n  string source = 5;|' >/dev/null
echo "ok   accepted: adding a field"
rejects "changing a field number" 'Previously present field "3"' 's|primary_site = 3|primary_site = 9|'
rejects "changing a field type" 'changed type' 's|string birth_date = 3|int64 birth_date = 3|'
rejects "renaming a method" 'Previously present RPC "SubmitReport"' 's|rpc SubmitReport(|rpc SendReport(|'
