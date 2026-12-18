# Sourced by the other scripts. Sets `environment` and a `kubectl` array bound to it.
environment="${ENVIRONMENT:-dev}"
case "$environment" in
  dev | preview) ;;
  *) echo "ENVIRONMENT must be dev or preview, got: $environment" >&2; exit 2 ;;
esac
kubectl=(kubectl --context "kind-${KIND_CLUSTER_NAME:-paved-road}" --namespace "$environment")
