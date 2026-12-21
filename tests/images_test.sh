#!/usr/bin/env bash
# Checks which images are built, and how a new version is proposed and promoted. Works on a throwaway
# copy of the repository with a local "origin", so it needs no network, Docker or GitHub.
set -euo pipefail
cd "$(dirname "$0")/.."

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL $1" >&2; exit 1; }
equals() { [ "$1" = "$2" ] || fail "$3: expected '$2', got '$1'"; echo "ok   $3"; }

mkdir "$work/repo" "$work/bin"
git ls-files -z --cached --others --exclude-standard | while IFS= read -r -d '' file; do
  # A deleted file is still listed until the deletion is committed.
  if [ -e "$file" ] && [[ "$file" != */deploy/image.yaml ]]; then printf '%s\0' "$file"; fi
done | xargs -0 tar -cf - | tar -xf - -C "$work/repo"
cd "$work/repo"
git init --quiet --initial-branch main
git config user.name test
git config user.email test@example.com
git config commit.gpgsign false
commit() { git add -A && git commit --quiet --allow-empty -m "$1"; }
git init --quiet --bare "$work/origin"
git remote add origin "$work/origin"
publish_main() { git push --quiet --force origin main; }
names() { ./scripts/images.sh changed "$@" | jq -r '[.[].name] | sort | join(" ")'; }
commit start

# A fake docker whose registry calls fail $FAILURES times, like a registry that has a bad moment.
cat >"$work/bin/docker" <<'SH'
#!/usr/bin/env bash
case "$1 ${2:-} ${3:-}" in
  "version "*) echo amd64 ;;
  "buildx imagetools inspect") exit 1 ;;
  "build "*) ;;
  "push "* | "buildx imagetools create")
    count=$(($(cat "$TRIES" 2>/dev/null || echo 0) + 1)); echo "$count" >"$TRIES"
    [ "$count" -gt "$FAILURES" ] || { echo "unknown blob" >&2; exit 1; } ;;
esac
SH
chmod +x "$work/bin/docker"
registry_call() {
  rm -f "$work/tries"
  PATH="$work/bin:$PATH" TRIES="$work/tries" FAILURES="$1" IMAGE_RETRY_DELAY=0 ./scripts/images.sh "$2" router >/dev/null 2>&1
}
registry_call 2 push || fail "a push that fails twice was not retried"
equals "$(cat "$work/tries")" 3 "a failed push is retried"
registry_call 2 join || fail "joining that fails twice was not retried"
equals "$(cat "$work/tries")" 3 "failed joining is retried"
if registry_call 9 push; then fail "a push that always fails succeeded"; fi
equals "$(cat "$work/tries")" 3 "a push gives up after three attempts"

# Other services may be added later, so compare with the full list instead of fixed names.
all="$(./scripts/images.sh list | cut -d' ' -f1 | sort | tr '\n' ' ' | sed 's/ $//')"
[[ " $all " == *" intake "* && " $all " == *" referral-worker "* ]] || fail "services are missing: $all"
equals "$(names)" "$all" "a service that was never released is built"

change() {
  git checkout --quiet -B change main
  mkdir -p "$(dirname "$1")"
  echo "# change" >>"$1"
  commit "change $1"
}
change services/router-go/main.go
equals "$(names main)" router "a code change builds only that service"
change proto/referrals/intake/v1/intake.proto
equals "$(names main)" intake "a contract change builds the service that contains it"
change services/hello/deploy/values.yaml
equals "$(names main)" "" "a settings change builds nothing"
change docs/note.md
equals "$(names main)" "" "a documentation change builds nothing"
mkdir -p services/extra/deploy
echo "FROM scratch" >services/extra/Dockerfile
printf 'image:\n  repository: paved-road/extra\n' >services/extra/deploy/values.yaml
commit "new service"
equals "$(names main)" extra "a new service is found without editing the workflow"
printf 'image:\n  repository: paved-road/$(id)\n' >services/extra/deploy/values.yaml
if ./scripts/images.sh list >/dev/null 2>&1; then fail "a name with shell characters was accepted"; fi
echo "ok   rejected: a name with shell characters"
git checkout --quiet --force main

publish_main
first="$(git rev-parse HEAD)"
git checkout --quiet --detach
./scripts/propose-image-tags.sh >/dev/null
[ "$(git diff --name-only main origin/image-tags | wc -l)" -gt 0 ] || fail "nothing was proposed"
equals "$(git diff --name-only main origin/image-tags | grep -vc '/deploy/image\.yaml$' || true)" 0 "a proposal only changes image tags"
output="$(helm template example platform/charts/service --values workflows/deploy/values.yaml --values workflows/deploy/image.yaml)"
[[ "$output" == *"/referral-worker:$first\""* ]] || fail "the chart does not use the released tag"
echo "ok   the chart deploys the released tag"

# gh and curl are replaced, so this shows what would be sent to GitHub.
printf '#!/bin/sh\necho "$@" >>"%s/gh.log"\n' "$work" >"$work/bin/gh"
printf '#!/bin/sh\n[ ! -e "%s/private" ] && echo "{}"\n' "$work" >"$work/bin/curl"
chmod +x "$work/bin/gh" "$work/bin/curl"
promote() { PATH="$work/bin:$PATH" ./scripts/promote.sh 2>&1; }
git checkout --quiet --force main
touch "$work/private"
if output="$(promote)"; then fail "an image that nobody can pull was promoted"; fi
[[ "$output" == *"Check that the package is public"* ]] || fail "unexpected error: $output"
echo "ok   rejected: an image that cannot be pulled without a login"
rm "$work/private"
promote >/dev/null
grep -q "pr create --base main --head promote/" "$work/gh.log" || fail "no pull request was opened"
echo "ok   make promote opens a pull request"

git merge --quiet --squash origin/image-tags >/dev/null
commit "release"
publish_main
equals "$(names)" "" "merging a release builds nothing, so CI does not loop"
[[ "$(promote)" == *"Nothing to promote"* ]] || fail "a merged release was promoted again"
echo "ok   a merged release is not promoted again"

echo "# change" >>services/router-go/main.go
commit "change the router"
echo "# change" >>docs/note.md
commit "change the docs"
publish_main
equals "$(names)" router "a change stays due for release until it is promoted"
git checkout --quiet --detach HEAD~1
[[ "$(./scripts/propose-image-tags.sh)" == *"main has moved on"* ]] || fail "an old run replaced a newer proposal"
echo "ok   an old run cannot replace a newer proposal"
