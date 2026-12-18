.DEFAULT_GOAL := help

-include .env
KIND_CLUSTER_NAME ?= paved-road
export KIND_CLUSTER_NAME

# Every kubectl call names its context, so a target never touches another cluster.
KUBECTL := kubectl --context kind-$(KIND_CLUSTER_NAME)

.PHONY: help up down test test-cluster require-%

help: ## Show available targets
	@awk -F ':.*## ' '/^[a-z-]+:.*## / { printf "  %-13s %s\n", $$1, $$2 }' Makefile

up: require-docker require-kind require-kubectl ## Create the local cluster and its namespaces
	@if kind get clusters 2>/dev/null | grep -qx "$(KIND_CLUSTER_NAME)"; then \
		echo "Cluster $(KIND_CLUSTER_NAME) already exists"; \
	else \
		kind create cluster --name "$(KIND_CLUSTER_NAME)" --config platform/kind/cluster.yaml --wait 180s; \
	fi
	@$(KUBECTL) apply -f platform/kind/namespaces.yaml

down: require-kind ## Delete the local cluster and everything in it
	@kind delete cluster --name "$(KIND_CLUSTER_NAME)"

test: ## Run repository checks
	@./tests/repo_test.sh

test-cluster: require-kind require-kubectl ## Create and delete a throwaway cluster to test up and down
	@./tests/cluster_test.sh

require-%:
	@command -v $* >/dev/null || { echo "$* is required but not installed" >&2; exit 1; }
