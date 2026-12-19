#!/usr/bin/env bash
# Builds a service, loads its image into kind and prints the tag.
# Usage: build-image.sh <name> <folder>
# Extra docker build arguments come from <folder>/deploy/build-args, one per line. Their paths are
# relative to the current directory, so run this at the top of the checkout to build.
set -euo pipefail

name="$1"
folder="$2"
shift 2
if [ -f "$folder/deploy/build-args" ]; then
  while IFS= read -r argument || [ -n "$argument" ]; do
    if [ -n "$argument" ]; then set -- "$@" "$argument"; fi
  done <"$folder/deploy/build-args"
fi

# The tag comes from the content of the image. The same code keeps the same tag, so nothing restarts.
# Provenance is off because it records the build time, which would give every build a new ID.
image_id="$(docker build --quiet --provenance=false "$@" "$folder")"
tag="${image_id#sha256:}"
tag="${tag:0:12}"
docker tag "$image_id" "paved-road/$name:$tag"
kind load docker-image "paved-road/$name:$tag" --name "${KIND_CLUSTER_NAME:-paved-road}" >&2
echo "$tag"
