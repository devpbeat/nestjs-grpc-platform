.DEFAULT_GOAL := help

-include .env
KIND_CLUSTER_NAME ?= paved-road
SYNTHEA_POPULATION ?= 200
SYNTHEA_SEED ?= 42
# Where the deploy targets and their tests act: dev or preview.
ENVIRONMENT ?= dev
export KIND_CLUSTER_NAME ENVIRONMENT SYNTHEA_POPULATION SYNTHEA_SEED

# Every kubectl call names its context, so a target never touches another cluster.
KUBECTL := kubectl --context kind-$(KIND_CLUSTER_NAME)

.PHONY: help all quickstart up down postgres hello jobs temporal temporal-ui encryption-key worker router intake deploy new-service referral review monitoring analytics grafana demo demo-public demo-retry demo-failures previews previews-uninstall preview preview-delete previews-sync previews-demo data contracts generate migrations migrate promote argocd argocd-ui argocd-remove pause resume test test-argocd test-argocd-remove test-cluster test-hello test-postgres test-jobs test-temporal test-monitoring test-tracing test-analytics test-worker test-encryption test-review test-intake test-contracts test-migrations test-migrate test-scaffold test-data require-%

help: ## Show available targets
	@awk -F ':.*## ' '/^[a-z-]+:.*## / { printf "  %-15s %s\n", $$1, $$2 }' Makefile

all: require-docker require-kind require-kubectl require-helm require-grpcurl ## Install what is missing, open every UI and send traffic (Ctrl+C stops)
	@./scripts/all.sh

quickstart: require-docker require-kind require-kubectl require-helm ## Create the cluster, install everything and send one report
	@./scripts/quickstart.sh

up: require-docker require-kind require-kubectl ## Create the local cluster and its namespaces
	@if kind get clusters 2>/dev/null | grep -qx "$(KIND_CLUSTER_NAME)"; then \
		echo "Cluster $(KIND_CLUSTER_NAME) already exists"; \
	else \
		kind create cluster --name "$(KIND_CLUSTER_NAME)" --config platform/kind/cluster.yaml --wait 180s; \
	fi
	@$(KUBECTL) apply -f platform/kind/namespaces.yaml

down: require-kind ## Delete the local cluster and everything in it
	@kind delete cluster --name "$(KIND_CLUSTER_NAME)"

postgres: require-kubectl require-helm ## Install the database operators and create a database
	@./scripts/deploy-postgres.sh

hello: require-docker require-kind require-kubectl require-helm ## Build and deploy the hello service (run make postgres first)
	@./scripts/deploy-hello.sh

jobs: require-kubectl ## Run the one-off Job and install the nightly CronJob
	@$(KUBECTL) -n dev apply -f services/hello/jobs
	@$(KUBECTL) -n dev wait --for=condition=Complete job/add-visits-index --timeout=120s

temporal: require-kubectl require-helm ## Install Temporal and its database
	@./scripts/deploy-temporal.sh

temporal-ui: require-kubectl ## Open the Temporal Web UI on http://localhost:8233 (namespace referrals-dev)
	@echo "Temporal Web UI: http://localhost:8233 (press Ctrl+C to stop)"
	@./scripts/forward.sh temporal temporal-web 8233:8080

monitoring: require-kubectl require-helm ## Install Prometheus, Grafana and Jaeger
	@./scripts/deploy-monitoring.sh

analytics: require-kubectl require-node ## Let Grafana show volume and time to navigation (run make postgres and monitoring first)
	@./scripts/deploy-analytics.sh

grafana: require-kubectl ## Open the dashboard on http://localhost:3300
	@echo "Grafana: http://localhost:3300 (press Ctrl+C to stop)"
	@./scripts/forward.sh monitoring monitoring-grafana 3300:80

encryption-key: require-kubectl ## Create the key that encrypts workflow payloads, if it does not exist
	@./scripts/encryption-key.sh

worker: require-docker require-kind require-kubectl require-helm ## Build and deploy the Temporal worker (run make postgres and temporal first)
	@./scripts/encryption-key.sh
	@./scripts/migrate.sh
	@./scripts/deploy-service.sh referral-worker workflows

router: require-docker require-kind require-kubectl require-helm ## Build and deploy the Go service that picks a navigator team
	@./scripts/deploy-service.sh router services/router-go

intake: require-docker require-kind require-kubectl require-helm ## Build and deploy the gRPC intake service (run make temporal first)
	@./scripts/encryption-key.sh
	@./scripts/deploy-service.sh intake services/intake-nest

# "$$name" comes from the environment, where make puts it. The shell never interprets its content.
deploy: require-docker require-kind require-kubectl require-helm ## Build and deploy any service: make deploy name=notifier
	@./scripts/deploy.sh "$$name"

new-service: require-node ## Create a service from the template: make new-service name=notifier
	@node scripts/new-service.mjs "$$name"

referral: require-kubectl ## Send one synthetic report through the pipeline
	@$(KUBECTL) -n $(ENVIRONMENT) exec deployment/referral-worker -- node dist/submit.js

review: require-kubectl ## Settle a waiting match: make review REPORT=id DECISION=approve|reject
	@./scripts/review.sh "$(REPORT)" "$(DECISION)"

demo: require-kubectl require-grpcurl ## Send synthetic traffic and show it on the dashboard
	@./scripts/demo.sh

demo-public: require-kubectl require-grpcurl require-cloudflared ## Same as demo, with a temporary public link
	@./scripts/demo.sh --public

demo-retry: require-kubectl ## Fail a step, kill the worker and watch the workflow recover
	@./scripts/demo-retry.sh

demo-failures: require-kubectl ## Show failing probes and an out-of-memory kill
	@./scripts/demo-failures.sh

previews: require-kubectl require-helm ## Install Diverge and a gateway, for previews of pull requests
	@./scripts/install-diverge.sh

previews-uninstall: require-kubectl require-helm ## Remove every preview, Diverge and the gateway
	@./scripts/install-diverge.sh --uninstall

preview: require-docker require-kind require-kubectl require-node ## Preview a pull request next to dev: make preview PR=number
	@./scripts/preview.sh create "$$PR"

preview-delete: require-kubectl ## Remove a preview: make preview-delete PR=number
	@./scripts/preview.sh delete "$$PR"

previews-sync: require-kubectl require-node ## Remove the previews of closed pull requests
	@./scripts/preview.sh sync

previews-demo: require-docker require-kind require-kubectl require-grpcurl ## Run two previews at once, check that they are isolated and remove them
	@./scripts/demo-previews.sh

data: ## Generate synthetic patients in data/output
	@./data/generate.sh

contracts: require-buf ## Lint the Protobuf contracts and look for breaking changes
	@./scripts/check-contracts.sh

generate: require-buf require-npm require-go ## Regenerate code from the Protobuf contracts
	@./scripts/generate.sh

migrations: require-docker ## Check the database migrations and look for unsafe changes
	@./scripts/check-migrations.sh

migrate: require-kubectl ## Apply the pipeline migrations
	@./scripts/migrate.sh

promote: require-gh require-jq ## Open a pull request that releases the images CI published last
	@./scripts/promote.sh

argocd: require-kubectl require-helm ## Install Argo CD and let it manage the cluster from Git
	@./scripts/deploy-argocd.sh

argocd-ui: require-kubectl ## Open the Argo CD UI on http://localhost:8090
	@echo "Argo CD: http://localhost:8090 (press Ctrl+C to stop)"
	@./scripts/forward.sh argocd argocd-server 8090:80

argocd-remove: require-kubectl require-helm require-jq ## Remove Argo CD and keep everything it managed running
	@./scripts/remove-argocd.sh

pause: require-kubectl ## Stop Argo CD from undoing your changes: make pause APP=name
	@$(KUBECTL) -n argocd annotate --overwrite application "$(APP)" argocd.argoproj.io/skip-reconcile=true

resume: require-kubectl ## Let Argo CD manage every application again
	@$(KUBECTL) -n argocd annotate --overwrite application --all \
		argocd.argoproj.io/skip-reconcile- argocd.argoproj.io/refresh=normal >/dev/null
	@echo "Argo CD manages every application again"

test: require-node require-kubectl require-go require-helm require-jq ## Run repository checks and unit tests
	@./tests/repo_test.sh
	@./tests/forward_test.sh
	@./tests/charts_test.sh
	@./tests/images_test.sh
	@./tests/previews_test.sh
	@./tests/gitops_test.sh
	@./scripts/test-services.sh

test-argocd: require-kubectl ## Check that Argo CD follows Git and undoes manual changes
	@./tests/argocd_test.sh

test-argocd-remove: require-kubectl require-jq ## Remove Argo CD and check that local deploys work again
	@./tests/argocd_remove_test.sh

test-cluster: require-kind require-kubectl ## Create and delete a throwaway cluster to test up and down
	@./tests/cluster_test.sh

test-hello: require-kubectl ## Call the deployed hello service
	@./tests/hello_test.sh

test-postgres: require-kubectl ## Check that data survives deleting the Postgres Pod
	@./tests/postgres_test.sh

test-jobs: require-kubectl ## Check Job retries, cleanup and the CronJob schedule
	@./tests/jobs_test.sh

test-temporal: require-kubectl ## Check the Temporal installation
	@./tests/temporal_test.sh

test-monitoring: require-kubectl ## Check that every service is measured and every panel works
	@./tests/monitoring_test.sh

test-analytics: require-kubectl require-node ## Check the aggregates and what a dashboard visitor can read
	@./tests/analytics_test.sh

test-tracing: require-kubectl require-grpcurl ## Follow one report through its trace
	@./tests/tracing_test.sh

test-worker: require-kubectl ## Run a report through the deployed worker
	@./tests/worker_test.sh

test-encryption: require-kubectl ## Check that Temporal stores workflow payloads only encrypted
	@./tests/encryption_test.sh

test-review: require-kubectl ## Approve and reject uncertain matches on the cluster
	@./tests/review_test.sh

test-intake: require-kubectl require-grpcurl ## Submit a report over gRPC and follow it to Postgres
	@./tests/intake_test.sh

test-contracts: require-buf ## Check that breaking contract changes are rejected
	@./tests/contracts_test.sh

test-migrations: require-docker ## Check that unsafe migrations are rejected
	@./tests/migrations_test.sh

test-migrate: require-kubectl require-docker ## Break and repair a migration on a throwaway database
	@./tests/migrate_test.sh

test-scaffold: require-docker require-node require-buf require-go require-kubectl require-helm ## Create a service in a copy of the repository and run every check on it
	@./tests/scaffold_test.sh

test-data: ## Check that synthetic data is repeatable
	@./tests/data_test.sh

require-%:
	@command -v $* >/dev/null || { echo "$* is required but not installed" >&2; exit 1; }
