#!/usr/bin/env bash
# Creates the cluster and installs everything the pipeline needs, then sends one report through it.
# Steps that do not need each other run at the same time. Safe to run again.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/environment.sh

logs="$(mktemp -d)"
started=$SECONDS

# Usage: step <make target>. Prints one line, and the log only if the step fails.
step() {
  local began=$SECONDS
  if make --no-print-directory "$1" >"$logs/$1" 2>&1; then
    printf 'ok   make %-11s %4ss\n' "$1" $((SECONDS - began))
  else
    printf 'FAIL make %s\n' "$1" >&2
    tail -20 "$logs/$1" >&2
    return 1
  fi
}
# Usage: together <make target>... Waits for all of them, so a failure leaves nothing running.
together() {
  local pids=() failed=0 target pid
  for target in "$@"; do step "$target" & pids+=("$!"); done
  for pid in "${pids[@]}"; do wait "$pid" || failed=1; done
  return "$failed"
}

step up
# Both databases need it. Installing it once avoids two installations at the same time.
./scripts/install-postgres-operator.sh >"$logs/operator" 2>&1 || { tail -20 "$logs/operator" >&2; exit 1; }
together postgres temporal monitoring router
# These need the databases and Temporal.
together worker intake
step referral
rm -rf "$logs"
echo "Ready in $((SECONDS - started)) seconds. Watch it work with: make demo"
