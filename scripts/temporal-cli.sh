# Sourced after environment.sh. Runs the Temporal CLI inside the cluster, in this environment.
# Payloads are encrypted: the CLI sends them to the worker's codec server to read or write them.
temporal() {
  kubectl --context "kind-${KIND_CLUSTER_NAME:-paved-road}" -n temporal exec deployment/temporal-admintools -- \
    temporal "$@" --namespace "referrals-$environment" --codec-endpoint "http://referral-worker.$environment:8080"
}

# The same, without the codec server: shows payloads exactly as Temporal stores them.
temporal_raw() {
  kubectl --context "kind-${KIND_CLUSTER_NAME:-paved-road}" -n temporal exec deployment/temporal-admintools -- \
    temporal "$@" --namespace "referrals-$environment"
}
