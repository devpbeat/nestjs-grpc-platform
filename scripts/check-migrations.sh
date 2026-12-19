#!/usr/bin/env bash
# Checks the migrations of every database in db/: file integrity, valid SQL and unsafe changes.
# Usage: check-migrations.sh [git ref]   (default: origin/main)
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/atlas.sh

base="${1:-origin/main}"
git rev-parse --verify --quiet "$base^{commit}" >/dev/null || { echo "Unknown git ref: $base" >&2; exit 2; }

check_database() {
  local migrations="$1/migrations" edited removed total merged new
  echo "== $1"

  # A merged migration may already have run somewhere. Editing it would make databases differ.
  edited="$(git diff --name-only --diff-filter=d "$base" -- "$migrations/*.sql" |
    while read -r file; do if git cat-file -e "$base:$file" 2>/dev/null; then echo "$file"; fi; done)"
  removed="$(git diff --name-only --no-renames --diff-filter=D "$base" -- "$migrations/*.sql")"
  if [ -n "$edited$removed" ]; then
    printf 'These migrations are already merged. Add a new one instead:\n%s\n' "$edited$removed" >&2
    exit 1
  fi
  echo "ok   no merged migration was changed"

  reject_silent_guards "$migrations"/*.sql
  echo "ok   no migration can silently do nothing"

  atlas "$PWD/$1" migrate validate --env ci
  echo "ok   the migrations are valid and match atlas.sum"

  total="$(find "$migrations" -name '*.sql' | wc -l | tr -d ' ')"
  merged="$(git ls-tree --name-only "$base" "$migrations/" | grep -c '\.sql$' || true)"
  new=$((total - merged))
  if [ "$new" -eq 0 ]; then
    echo "ok   no new migrations to lint"
    return
  fi
  atlas "$PWD/$1" migrate lint --env ci --latest "$new"
  echo "ok   $new new migration(s) passed the lint"
}

trap stop_dev_database EXIT
start_dev_database
for database in db/*; do check_database "$database"; done
