# paved-road

A local-first platform that runs a synthetic oncology referral pipeline on Kubernetes. It shows how
a platform team can give developers a paved road: self-service commands, typed contracts, guardrails
in CI and GitOps deployments.

**Status:** in progress. The pipeline runs end to end on a local cluster, with live metrics. Most of its
steps are stubs. GitOps and per-PR previews come next.

All data is synthetic. The project runs on a laptop with free tools.

## Quick path

You need Docker, [kind](https://kind.sigs.k8s.io/), `kubectl`, [Helm](https://helm.sh/) and
Node.js 24 or newer. Running the tests also needs Go.

```bash
cp .env.example .env
make up      # create the cluster with the dev and preview namespaces
make postgres  # install the database operators and create a database
make hello   # build and deploy the hello service
make hello ENVIRONMENT=preview   # same service, preview settings (needs its own postgres)
make temporal     # install Temporal
make worker       # build and deploy the pipeline worker
make router       # build and deploy the Go service that picks a navigator team
make intake       # build and deploy the gRPC service that receives reports
make referral     # send one synthetic report through the pipeline
make monitoring   # install Prometheus and Grafana
make grafana      # open the live dashboard on http://localhost:3300
make analytics    # add a dashboard with volume and time to navigation
make promote      # open a pull request that releases the images CI published
make demo         # send synthetic traffic and watch it on the dashboard
make demo-retry   # break a step, delete the worker and watch it recover
make temporal-ui  # open its Web UI on http://localhost:8233
make new-service name=notifier   # create a service from the template
make deploy name=notifier        # build it and run it in dev
make jobs    # run a one-off Job and install a nightly CronJob
make contracts   # check the Protobuf contracts (needs buf)
make migrations  # check the database migrations for unsafe changes
make data    # generate about 200 synthetic patients (needs Java 17 or newer)
make help    # list every command
make down    # delete the cluster
```

## The pipeline

A pathology report arrives over gRPC and starts a Temporal workflow:

```
upload → map → validate → match patient → commit → reconcile → notify navigator
```

Failed steps are retried without losing progress, even if the worker is deleted halfway. Uncertain
patient matches [wait for a person](docs/temporal/human-review.md) to decide.

![Temporal Web UI showing a failing step being retried until the workflow completes](docs/temporal/retry.gif)

Run `make demo-retry` to see it yourself, or read [how retries work](docs/temporal/retries.md).

## Try a pull request before merging it

`make preview PR=7` runs the services that a pull request changed next to dev. Calls with the header
`x-preview-env: pr-7` reach them, every other call reaches dev. See [previews](docs/platform/previews.md).

## Is it healthy?

`make demo` sends synthetic traffic and shows it live. To let someone else watch, see
[the live demo](docs/observability/demo.md).

`make grafana` opens [one dashboard](docs/observability/dashboard.md) for the whole pipeline: reports
received and finished, errors, retries and waiting time. Each alert says
[what to do](docs/observability/alerts.md).

For one report, a [trace](docs/observability/tracing.md) shows every step with its duration, from the gRPC
call through the workflow to the last activity.

`make analytics` adds a second one with [results](docs/observability/analytics.md): how many referrals
arrive for each primary site, and how long until a navigator knows about them.

## Repository layout

| Path | Purpose |
|---|---|
| `proto/` | [Protobuf contracts](docs/contracts/protobuf.md) |
| `services/` | [Intake](docs/contracts/intake.md) (NestJS), [router](docs/contracts/router.md) (Go) and the hello service |
| `workflows/` | Temporal worker |
| `db/` | [Atlas migrations](docs/database/migrations.md) |
| `.github/` | CI, including [image publishing](docs/platform/publishing.md) |
| `platform/` | Cluster config, the [shared Helm chart](docs/platform/service-chart.md), [monitoring](docs/observability/dashboard.md), Argo CD and previews |
| `templates/` | [Template for new services](docs/platform/new-service.md) |
| `data/` | Synthetic data scripts |
| `docs/adr/` | Architecture Decision Records |
| `scripts/` | Deployment helpers |
| `tests/` | Repository checks |

## Decisions

- [ADR 0001: Use Temporal instead of a task chain](docs/adr/0001-temporal-over-task-chain.md)
- [ADR 0002: Use gRPC and Protobuf between internal services](docs/adr/0002-grpc-for-internal-services.md)
- [ADR 0003: Manage the schema with Atlas instead of Liquibase](docs/adr/0003-atlas-for-schema-changes.md)
- [ADR 0004: Keep analytics in Postgres until a signal says otherwise](docs/adr/0004-when-an-olap-engine-is-worth-it.md)

## Roadmap

### M0: Bootstrap

- [x] [#1](https://github.com/devpbeat/nestjs-grpc-platform/issues/1) Repo skeleton, README stub and Makefile
- [x] [#2](https://github.com/devpbeat/nestjs-grpc-platform/issues/2) kind cluster config and `make up`
- [x] [#3](https://github.com/devpbeat/nestjs-grpc-platform/issues/3) Synthea script for synthetic patients

### M1: Kubernetes fundamentals

- [x] [#4](https://github.com/devpbeat/nestjs-grpc-platform/issues/4) Hello service: Deployment, Service, ConfigMap, Secret
- [x] [#5](https://github.com/devpbeat/nestjs-grpc-platform/issues/5) Probes, requests and limits
- [x] [#6](https://github.com/devpbeat/nestjs-grpc-platform/issues/6) CloudNativePG Postgres cluster
- [x] [#7](https://github.com/devpbeat/nestjs-grpc-platform/issues/7) Job and CronJob examples
- [x] [#8](https://github.com/devpbeat/nestjs-grpc-platform/issues/8) Kustomize overlays for dev and preview

### M2: Temporal

- [x] [#9](https://github.com/devpbeat/nestjs-grpc-platform/issues/9) Temporal in the cluster with Web UI
- [x] [#10](https://github.com/devpbeat/nestjs-grpc-platform/issues/10) TypeScript worker with the import workflow
- [x] [#11](https://github.com/devpbeat/nestjs-grpc-platform/issues/11) Per-activity retries and failure injection
- [x] [#12](https://github.com/devpbeat/nestjs-grpc-platform/issues/12) Idempotent commit activity
- [x] [#13](https://github.com/devpbeat/nestjs-grpc-platform/issues/13) Human review signal, timeout and state query
- [x] [#14](https://github.com/devpbeat/nestjs-grpc-platform/issues/14) ADR: Temporal over a Celery-style task chain

### M3: Contracts

- [x] [#15](https://github.com/devpbeat/nestjs-grpc-platform/issues/15) Proto contracts with buf in CI
- [x] [#16](https://github.com/devpbeat/nestjs-grpc-platform/issues/16) NestJS gRPC intake service
- [x] [#17](https://github.com/devpbeat/nestjs-grpc-platform/issues/17) (Optional) Go router service
- [x] [#18](https://github.com/devpbeat/nestjs-grpc-platform/issues/18) ADR: gRPC and Protobuf vs REST and JSON

### M4: Schema as code

- [x] [#19](https://github.com/devpbeat/nestjs-grpc-platform/issues/19) Atlas versioned migrations with lint in CI
- [x] [#20](https://github.com/devpbeat/nestjs-grpc-platform/issues/20) Atlas Kubernetes Operator
- [x] [#21](https://github.com/devpbeat/nestjs-grpc-platform/issues/21) Expand and contract demo
- [x] [#22](https://github.com/devpbeat/nestjs-grpc-platform/issues/22) ADR: Atlas vs Liquibase

### M5: GitOps

- [x] [#23](https://github.com/devpbeat/nestjs-grpc-platform/issues/23) Shared Helm chart for all services
- [ ] [#24](https://github.com/devpbeat/nestjs-grpc-platform/issues/24) Argo CD app-of-apps
- [x] [#25](https://github.com/devpbeat/nestjs-grpc-platform/issues/25) CI pipeline: build, test, publish, bump

### M6: Previews

- [x] [#26](https://github.com/devpbeat/nestjs-grpc-platform/issues/26) Diverge per-PR previews
- [x] [#27](https://github.com/devpbeat/nestjs-grpc-platform/issues/27) Per-preview database schema

### M7: Observability

- [x] [#28](https://github.com/devpbeat/nestjs-grpc-platform/issues/28) OpenTelemetry traces across the pipeline
- [x] [#29](https://github.com/devpbeat/nestjs-grpc-platform/issues/29) Prometheus and Grafana dashboards

### M8: Analytics (optional)

- [x] [#30](https://github.com/devpbeat/nestjs-grpc-platform/issues/30) Pipeline aggregates
- [x] [#31](https://github.com/devpbeat/nestjs-grpc-platform/issues/31) ADR: When an OLAP engine is worth it

### M9: Paved road

- [x] [#32](https://github.com/devpbeat/nestjs-grpc-platform/issues/32) `make new-service` scaffolding
- [ ] [#33](https://github.com/devpbeat/nestjs-grpc-platform/issues/33) README: architecture, quickstart and demo
