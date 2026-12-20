#!/usr/bin/env bash
# Adds one migration at a time to a copy of the folder and checks what the lint says.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/atlas.sh

work="$(mktemp -d)"
trap 'stop_dev_database; rm -rf "$work"' EXIT
start_dev_database

lint_with() {
  rm -rf "$work/db"
  cp -R db/pipeline "$work/db"
  echo "$1" >"$work/db/migrations/29990101000000_test.sql"
  atlas "$work/db" migrate hash --env ci
  atlas "$work/db" migrate lint --env ci --latest 1 2>&1
}
rejects() {
  local name="$1" expected="$2" sql="$3" output
  if output="$(lint_with "$sql")"; then echo "FAIL $name was accepted" >&2; exit 1; fi
  [[ "$output" == *"$expected"* ]] || { echo "FAIL $name: $output" >&2; exit 1; }
  echo "ok   rejected: $name"
}

lint_with "ALTER TABLE referrals ADD COLUMN source text;" >/dev/null
echo "ok   accepted: adding an optional column"
rejects "dropping a column" "DS103" "ALTER TABLE referrals DROP COLUMN document_key;"
# CASCADE, because Postgres itself refuses to drop a table that a view reads.
rejects "dropping a table" "DS102" "DROP TABLE referrals CASCADE;"
# Atlas sees a rename as dropping one column and adding another.
rejects "renaming a column" "DS103" "ALTER TABLE referrals RENAME COLUMN patient_id TO person_id;"
rejects "a required column without a default" "MF103" "ALTER TABLE referrals ADD COLUMN source text NOT NULL;"

# Atlas accepts this one, so our own rule has to catch it.
guard="$work/guard.sql"
echo "ALTER TABLE IF EXISTS referal ADD COLUMN source text;" >"$guard"
if reject_silent_guards "$guard" 2>/dev/null; then echo "FAIL a silent guard was accepted" >&2; exit 1; fi
echo "ok   rejected: a migration that would silently do nothing"
echo "ALTER TABLE referrals ADD COLUMN source text; -- no IF EXISTS here" >"$guard"
reject_silent_guards "$guard"
echo "ok   accepted: a comment that mentions the rule"

# A migration that was edited after its checksum was written.
rm -rf "$work/db" && cp -R db/pipeline "$work/db"
echo "-- edited" >>"$work/db/migrations/20261218000000_create_referrals.sql"
if atlas "$work/db" migrate validate --env ci >/dev/null 2>&1; then
  echo "FAIL an edited migration was accepted" >&2
  exit 1
fi
echo "ok   rejected: a migration that does not match atlas.sum"
