#!/usr/bin/env bash
# Checks which previews get removed. kubectl and curl are replaced, so it needs no cluster and no network.
set -euo pipefail
cd "$(dirname "$0")/.."

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
export CALLS="$work/calls" PULLS="$work/pulls"
mkdir "$work/bin"
# The cluster has the previews 7 and 8.
cat >"$work/bin/kubectl" <<'SH'
#!/usr/bin/env bash
case "$*" in
  *" get environments"*) printf 'pr-7\npr-8\n' ;;
  *) echo "$*" >>"$CALLS" ;;
esac
SH
cat >"$work/bin/curl" <<'SH'
#!/usr/bin/env bash
[[ "$*" == *"page=1" ]] || { echo '[]'; exit; }
cat "$PULLS"
SH
chmod +x "$work/bin/"*

preview() {
  : >"$CALLS"
  PATH="$work/bin:$PATH" ./scripts/preview.sh "$@" >"$work/output" 2>&1
}
fail() {
  echo "FAIL $1" >&2
  cat "$work/output" "$CALLS" >&2
  exit 1
}

for number in "" 0 -1 007 1a 'pr-1' '1 -l x' '*' 1234567890; do
  if preview delete "$number" || [ -s "$CALLS" ]; then fail "delete accepts '$number'"; fi
done
echo "ok   only a pull request number can name a preview"

echo '[{"number": 7}, {"number": 80}]' >"$PULLS"
preview sync || fail "sync stops with an error"
if ! grep -q 'preview=pr-8 ' "$CALLS" || grep -q 'pr-7' "$CALLS"; then fail "sync removes the wrong preview"; fi
echo "ok   sync removes the preview of a closed pull request and keeps the open one"

echo 'not JSON' >"$PULLS"
if preview sync || [ -s "$CALLS" ]; then fail "sync acts on a broken answer"; fi
rm "$PULLS"
if preview sync || [ -s "$CALLS" ]; then fail "sync acts without an answer"; fi
echo "ok   sync removes nothing when GitHub does not answer"
