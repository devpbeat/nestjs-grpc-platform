#!/usr/bin/env bash
# Creates, lists and removes previews of pull requests next to the dev environment.
#
#   preview.sh create <number>                   build a pull request and deploy what it changed
#   preview.sh create-from <number> <clone> <base>   the same for a local clone, compared with <base>
#   preview.sh list
#   preview.sh delete <number>
#   preview.sh delete-all
#   preview.sh sync                              delete the previews whose pull request is not open
set -euo pipefail
cd "$(dirname "$0")/.."
ENVIRONMENT=dev source scripts/environment.sh

CLI="ghcr.io/divergedev/diverge-cli:v0.39.0@sha256:103c9e12dd7e741d9cb26ee66c68e00e16a61112d69839d6a1a3aeec821c9851"
LABEL=paved-road/preview
source scripts/preview-database.sh

# Every name comes from the pull request number, so nothing else can end up in a command.
name_of() {
  [[ "$1" =~ ^[1-9][0-9]{0,8}$ ]] || { echo "Not a pull request number: '$1'" >&2; return 2; }
  echo "pr-$1"
}

repository() { git remote get-url origin | sed -E 's#^.*github\.com[:/]##; s#\.git$##'; }

# The public API needs no token. A preview never gets access to the repository.
github() { curl -fsSL -H 'Accept: application/vnd.github+json' "https://api.github.com/repos/$(repository)/$1"; }

# Usage: changed_services <clone> <base>. Asks Diverge, which gets no network and no cluster access.
changed_services() {
  docker run --rm --network none --volume "$1:/work:ro" --volume "$PWD/.diverge.yaml:/diverge.yaml:ro" \
    --env GIT_CONFIG_COUNT=1 --env GIT_CONFIG_KEY_0=safe.directory --env GIT_CONFIG_VALUE_0=/work \
    --workdir /work "$CLI" diff --config /diverge.yaml --base "$2" --output json |
    node -p 'JSON.parse(require("fs").readFileSync(0)).services.join(" ")'
}

# Usage: build <service> <clone> <folder in the clone>. Prints the tag of the image.
build() {
  local script="$PWD/scripts/build-image.sh"
  (cd "$2" && "$script" "$1" "$3")
}

# Usage: apply_environment <preview> <service> <image> <protocol> <port> <header> <queue> [database Secret]
# One Environment per service: Diverge copies the Deployment of that service from dev.
apply_environment() {
  local database="" extra=""
  if [ -n "${8:-}" ]; then
    database="database: {connectionRef: $8}"
    # The copied Deployment has the dev user here. The preview must not get its password.
    extra=', {name: PGUSER, value: unused}, {name: PGPASSWORD, value: unused}'
  fi
  "${kubectl[@]}" apply -f - >/dev/null <<YAML
apiVersion: divergedev.com/v1alpha1
kind: Environment
metadata:
  name: $1-$2
  labels: {$LABEL: $1}
spec:
  source: {provider: github, project: $(repository), branch: $1}
  deploy: {mode: delta, namespace: same, changedServices: [$2]}
  $database
  routing: {mode: header, headerKey: $6, headerValue: $1}
  serviceConfig:
    cloneBaseline: true
    serviceName: $2
    namespace: dev
    image: $3
    protocol: $4
    port: $5
    parentRef: diverge-gateway
    env: [{name: TEMPORAL_TASK_QUEUE, value: $7}$extra]
YAML
}

# Usage: wait_for <preview> <service> <image>
wait_for() {
  local deployment="deployment/$1-$2-$2"
  "${kubectl[@]}" wait --for=create "$deployment" --timeout=60s >/dev/null
  # On an update, the old version is still there for a moment.
  "${kubectl[@]}" wait --for=jsonpath='{.spec.template.spec.containers[0].image}'="$3" "$deployment" --timeout=60s >/dev/null
  "${kubectl[@]}" rollout status "$deployment" --timeout=120s >/dev/null
}

create_from() {
  local preview folder="$2" changed queue=referrals image worker_image=""
  preview="$(name_of "$1")"
  changed=" $(changed_services "$folder" "$3") "
  if [ -z "${changed// /}" ]; then
    echo "Pull request $1 changes no service, so there is nothing to preview"
    return
  fi
  if [[ "$changed" == *" referral-worker "* ]]; then
    # Without this setting, the new worker would take the work of dev.
    if ! grep -rqs TEMPORAL_TASK_QUEUE "$folder/workflows/src"; then
      echo "Pull request $1 has no TEMPORAL_TASK_QUEUE setting yet. Rebase it on main first" >&2
      return 1
    fi
    queue="referrals-$preview"
    worker_image="paved-road/referral-worker:$(build referral-worker "$folder" workflows)"
  fi
  if [[ "$changed" == *" intake "* ]]; then
    image="paved-road/intake:$(build intake "$folder" services/intake-nest)"
  else
    # Only intake can send work to the queue of the new worker, so run the dev version next to it.
    image="$("${kubectl[@]}" get deployment intake -o jsonpath='{.spec.template.spec.containers[0].image}')"
  fi

  if [ -n "$worker_image" ]; then
    create_database "$preview" "$folder"
    # Diverge always creates a route. The worker takes no calls, so nobody sends this header.
    apply_environment "$preview" referral-worker "$worker_image" http 8080 x-preview-worker "$queue" \
      "$preview-database"
    wait_for "$preview" referral-worker "$worker_image"
  fi
  # Last, because its route is what opens the preview.
  apply_environment "$preview" intake "$image" grpc 50051 x-preview-env "$queue"
  wait_for "$preview" intake "$image"
  echo "Preview $preview is ready (changed:${changed% }). Send the gRPC metadata 'x-preview-env: $preview'"
}

create() {
  local folder base
  name_of "$1" >/dev/null
  # Building a pull request runs its code on this computer, so strangers' forks are refused.
  base="$(github "pulls/$1" | node -e '
    const { state, head, base } = JSON.parse(require("fs").readFileSync(0));
    const fail = (message) => { console.error(message); process.exit(1); };
    if (state !== "open") fail("The pull request is not open");
    if (head.repo?.full_name !== base.repo.full_name) fail("The pull request comes from a fork. Read it first, then use create-from");
    console.log(base.sha);
  ')"
  folder="$(mktemp -d)"
  trap "rm -rf '$folder'" EXIT
  git clone --quiet "https://github.com/$(repository).git" "$folder"
  git -C "$folder" fetch --quiet origin "pull/$1/head"
  git -C "$folder" checkout --quiet FETCH_HEAD
  create_from "$1" "$folder" "$base"
}

list() {
  # The Secret is created first and deleted last, so it also finds a preview that failed halfway.
  "${kubectl[@]}" get environments.divergedev.com,secrets -l "$LABEL" \
    -o jsonpath="{range .items[*]}{.metadata.labels.paved-road/preview}{'\n'}{end}" | sort -u
}

delete() {
  local preview
  preview="$(name_of "$1")"
  # Waits until Diverge has removed the routes and the Pods.
  "${kubectl[@]}" delete environments.divergedev.com -l "$LABEL=$preview" --timeout=120s >/dev/null
  "${kubectl[@]}" delete atlasmigration -l "$LABEL=$preview" --timeout=60s >/dev/null
  drop_schema "$(schema_of "$preview")"
  "${kubectl[@]}" delete secret,configmap -l "$LABEL=$preview" >/dev/null
  echo "Removed preview $preview"
}

delete_all() {
  local preview
  for preview in $(list); do delete "${preview#pr-}"; done
}

# GitHub cannot call a cluster on a laptop, so the laptop asks GitHub instead.
sync() {
  local open="" page numbers preview number
  for page in $(seq 20); do
    # Fails if GitHub does not answer, before anything is deleted.
    numbers="$(github "pulls?state=open&per_page=100&page=$page" |
      node -p 'JSON.parse(require("fs").readFileSync(0)).map((pull) => pull.number).join(" ")')"
    [ -n "$numbers" ] || break
    open+=" $numbers"
  done
  for preview in $(list); do
    number="${preview#pr-}"
    if [[ " $open " == *" $number "* ]]; then echo "Kept preview $preview"; else delete "$number"; fi
  done
  echo "Previews match the open pull requests"
}

case "${1:-}:$#" in
  create:2) create "$2" ;;
  create-from:4) create_from "$2" "$(cd "$3" && pwd)" "$4" ;;
  delete:2) delete "$2" ;;
  list:1) list ;;
  delete-all:1) delete_all ;;
  sync:1) sync ;;
  *) sed -n '2,9s/^# \{0,1\}//p' "$0" >&2; exit 2 ;;
esac
