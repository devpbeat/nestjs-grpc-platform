.DEFAULT_GOAL := help

-include .env
KIND_CLUSTER_NAME ?= paved-road
export KIND_CLUSTER_NAME

.PHONY: help up down test

help: ## Show available targets
	@awk -F ':.*## ' '/^[a-z-]+:.*## / { printf "  %-8s %s\n", $$1, $$2 }' Makefile

up: ## Create the local cluster (not implemented yet, see issue 2)
	@echo "make up is not implemented yet: see issue 2" >&2; exit 1

down: ## Delete the local cluster (not implemented yet, see issue 2)
	@echo "make down is not implemented yet: see issue 2" >&2; exit 1

test: ## Run repository checks
	@./tests/repo_test.sh
