# Sourced after environment.sh. Runs the Temporal CLI inside the cluster, in this environment.
temporal() {
  kubectl --context "kind-${KIND_CLUSTER_NAME:-paved-road}" -n temporal exec deployment/temporal-admintools -- \
    temporal "$@" --namespace "referrals-$environment"
}
