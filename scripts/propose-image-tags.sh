#!/usr/bin/env bash
# Runs in CI after publishing. Puts the new image tags on the branch "image-tags", for `make promote`.
set -euo pipefail
cd "$(dirname "$0")/.."

commit="$(git rev-parse HEAD)"
# An older run must not replace the proposal of a newer merge.
newest="$(git ls-remote origin refs/heads/main | cut -f1)"
if [ "$commit" != "$newest" ]; then
  echo "main has moved on. The run for $newest will propose its own tags."
  exit 0
fi

changes="$(./scripts/images.sh tag)"
[ -n "$changes" ] || { echo "Every released version is up to date"; exit 0; }
git add -- '*/deploy/image.yaml'
git -c user.name="github-actions[bot]" \
  -c user.email="41898282+github-actions[bot]@users.noreply.github.com" \
  commit --quiet -m "chore: release images of ${commit:0:12}" -m "$changes"
# Always rebuilt from main, so a force push loses nothing: services that nobody promoted are still changed.
git push --quiet --force origin HEAD:refs/heads/image-tags
echo "Ready to release with make promote:"
echo "$changes"
