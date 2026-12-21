#!/usr/bin/env bash
# Builds and publishes the images of all services. CI runs it, and it works the same on a laptop.
# A service is any folder with a Dockerfile and deploy/values.yaml. Nothing else lists them.
#
#   images.sh list                  every service, as "name folder"
#   images.sh changed [git ref]     services to build, as JSON: changed since the ref, or without a ref,
#                                   changed since the version in deploy/image.yaml
#   images.sh build <name>          build one image for this machine
#   images.sh push <name>           build and push one image, tagged <commit>-<architecture>
#   images.sh join <name>           join the pushed architectures into one tag, <commit>
#   images.sh tag                   write the current commit into deploy/image.yaml of changed services
set -euo pipefail
cd "$(dirname "$0")/.."

registry="${IMAGE_REGISTRY:-ghcr.io/devpbeat/nestjs-grpc-platform}"
architectures=(amd64 arm64)
commit="$(git rev-parse HEAD)"

# The name is the one in deploy/values.yaml: "repository: paved-road/intake" becomes "intake".
list() {
  local file folder name
  for file in services/*/deploy/values.yaml workflows/deploy/values.yaml; do
    folder="${file%/deploy/values.yaml}"
    [ -f "$folder/Dockerfile" ] || continue
    name="$(sed -n 's|^  repository: paved-road/||p' "$file")"
    # These values end up in commands and in JSON, so accept nothing unexpected.
    if [[ ! "$name" =~ ^[a-z0-9-]+$ || ! "$folder" =~ ^[a-z0-9/-]+$ ]]; then
      echo "$file needs an image repository like paved-road/example" >&2
      return 1
    fi
    echo "$name $folder"
  done
}

folder_of() {
  list | awk -v name="$1" '$1 == name { print $2; found = 1 } END { exit !found }' ||
    { echo "Unknown service: $1" >&2; return 1; }
}

# Extra docker build arguments, one per line.
build_args() { if [ -f "$1/deploy/build-args" ]; then cat "$1/deploy/build-args"; fi; }

released_commit() { sed -n 's/^  tag: //p' "$1/deploy/image.yaml" 2>/dev/null || true; }

changed_since() {
  local from="$1" folder="$2" argument
  # An unknown commit (never released, or rewritten history) means: build it.
  git cat-file -e "$from^{commit}" 2>/dev/null || return 0
  # deploy/ holds settings, which are not part of the image. Only its build arguments are.
  local paths=("$folder/deploy/build-args")
  while read -r argument; do
    # "proto=proto" names a folder outside the service that goes into the image.
    if [ -d "${argument#*=}" ]; then paths+=("${argument#*=}"); fi
  done < <(build_args "$folder")
  ! git diff --quiet "$from" HEAD -- "$folder" ":(exclude)$folder/deploy" ||
    ! git diff --quiet "$from" HEAD -- "${paths[@]}"
}

changed() {
  local base="" services name folder from separator=""
  if [ -n "${1:-}" ]; then base="$(git merge-base "$1" HEAD)"; fi
  services="$(list)"
  printf '['
  while read -r name folder; do
    from="${base:-$(released_commit "$folder")}"
    changed_since "${from:-none}" "$folder" || continue
    printf '%s{"name":"%s","folder":"%s"}' "$separator" "$name" "$folder"
    separator=,
  done <<<"$services"
  printf ']\n'
}

build() {
  local name="$1" image="$2" folder argument arguments=()
  folder="$(folder_of "$name")"
  while IFS= read -r argument; do arguments+=("$argument"); done < <(build_args "$folder")
  docker build --provenance=false --tag "$image" \
    --label "org.opencontainers.image.revision=$commit" \
    --label "org.opencontainers.image.source=https://github.com/devpbeat/nestjs-grpc-platform" \
    ${arguments[@]+"${arguments[@]}"} "$folder"
}

# A published tag never changes, so running the workflow again skips what is already there.
published() { docker buildx imagetools inspect "$1" >/dev/null 2>&1; }

# Registries sometimes fail for a moment ("unknown blob", timeouts). Pushing the same tag again gives the
# same result, so a failed call is repeated: three attempts, waiting 5 and then 10 seconds.
retry() {
  local attempt delay="${IMAGE_RETRY_DELAY:-5}"
  for attempt in 1 2 3; do
    "$@" && return
    [ "$attempt" -lt 3 ] || break
    echo "Attempt $attempt of 3 failed, trying again in $((delay * attempt)) seconds" >&2
    sleep $((delay * attempt))
  done
  return 1
}

push() {
  local architecture image
  architecture="$(docker version --format '{{.Server.Arch}}')"
  image="$registry/$1:$commit-$architecture"
  if published "$image"; then echo "$image is already published"; return; fi
  build "$1" "$image"
  retry docker push --quiet "$image"
}

join() {
  local image="$registry/$1:$commit"
  if published "$image"; then echo "$image is already published"; return; fi
  retry docker buildx imagetools create --tag "$image" "${architectures[@]/#/$image-}"
}

tag() {
  local name folder
  changed | jq -r '.[] | "\(.name) \(.folder)"' | while read -r name folder; do
    cat >"$folder/deploy/image.yaml" <<YAML
# The released version. CI writes this file and \`make promote\` proposes it. Do not edit it by hand.
image:
  repository: $registry/$name
  tag: $commit
  pullPolicy: IfNotPresent
YAML
    echo "$name: $commit"
  done
}

case "${1:-}" in
  list) list ;;
  changed) changed "${2:-}" ;;
  build) build "$2" "paved-road/$2:$commit" ;;
  push) push "$2" ;;
  join) join "$2" ;;
  tag) tag ;;
  *) sed -n '2,12s/^# \{0,1\}//p' "$0" >&2; exit 2 ;;
esac
