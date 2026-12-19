#!/usr/bin/env bash
# Opens a pull request that releases the images CI published last. It uses your own GitHub login, so the
# repository needs no extra token and CI runs on the pull request.
set -euo pipefail
cd "$(dirname "$0")/.."

git fetch --quiet origin main
git fetch --quiet origin +refs/heads/image-tags:refs/remotes/origin/image-tags 2>/dev/null ||
  { echo "CI has not proposed any image tags yet" >&2; exit 1; }
proposal="$(git rev-parse origin/image-tags)"

files="$(git diff --name-only origin/main "$proposal" -- '*/deploy/image.yaml')"
[ -n "$files" ] || { echo "Nothing to promote: main already has these versions"; exit 0; }
other="$(git diff --name-only "origin/main...$proposal" | grep -v '/deploy/image\.yaml$' || true)"
[ -z "$other" ] || { printf 'The proposal changes more than image tags:\n%s\n' "$other" >&2; exit 1; }

# The cluster pulls without a password, so check that everybody can read each image.
rows=""
while read -r file; do
  new="$(git show "$proposal:$file")"
  image="$(sed -n 's/^  repository: //p' <<<"$new")"
  tag="$(sed -n 's/^  tag: //p' <<<"$new")"
  old="$(git show "origin/main:$file" 2>/dev/null | sed -n 's/^  tag: //p' || true)"
  path="${image#ghcr.io/}"
  token="$(curl -fsS "https://ghcr.io/token?scope=repository:$path:pull" 2>/dev/null | jq -r .token || true)"
  if ! curl -fsS -o /dev/null -H "Authorization: Bearer $token" \
    -H 'Accept: application/vnd.oci.image.index.v1+json' "https://ghcr.io/v2/$path/manifests/$tag" 2>/dev/null; then
    echo "$image:$tag cannot be pulled without a login." >&2
    echo "Check that the package is public, in its settings on GitHub, then try again." >&2
    exit 1
  fi
  rows+="| ${image##*/} | ${old:-none} | $tag |"$'\n'
done <<<"$files"

branch="promote/${proposal:0:12}"
git push --quiet origin "$proposal:refs/heads/$branch"
gh pr create --base main --head "$branch" \
  --title "$(git log -1 --format=%s "$proposal")" \
  --body "Releases the images that CI built from \`main\`. Only image tags change.

| Service | From | To |
|---|---|---|
$rows"
