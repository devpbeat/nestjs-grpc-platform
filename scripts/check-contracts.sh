#!/usr/bin/env bash
# Lints the Protobuf files and compares them with the base branch.
# Usage: check-contracts.sh [git ref]   (default: origin/main)
set -euo pipefail
cd "$(dirname "$0")/.."

base="${1:-origin/main}"
buf lint proto
echo "ok   buf lint"

if ! git rev-parse --verify --quiet "$base^{commit}" >/dev/null; then
  echo "Unknown git ref: $base" >&2
  exit 2
fi
if ! git cat-file -e "$base:proto/buf.yaml" 2>/dev/null; then
  echo "ok   $base has no contracts yet, nothing to compare"
  exit 0
fi

previous="$(mktemp -d)"
trap 'rm -rf "$previous"' EXIT
git archive "$base" proto | tar -x -C "$previous"
buf breaking proto --against "$previous/proto"
echo "ok   no breaking changes compared with $base"
