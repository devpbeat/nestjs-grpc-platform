# paved-road

A local-first platform that runs a synthetic oncology referral pipeline on Kubernetes. It shows how
a platform team can give developers a paved road: self-service commands, typed contracts, guardrails
in CI and GitOps deployments.

All data is synthetic. Everything runs on a laptop with free tools. The pipeline itself is real, but most
of its steps are [stubs](docs/temporal/pipeline.md), because the platform is the subject.

![One report in the Temporal Web UI, its trace, the results by primary site and the live dashboard](docs/demo.gif)

## Quickstart

You need Docker with at least 8 GB of memory, [kind](https://kind.sigs.k8s.io/), `kubectl`,
[Helm](https://helm.sh/) and Node.js 24 or newer.

```bash
make all          # install what is missing, open every UI and send traffic. Ctrl+C stops it
make down         # delete the cluster
```

`make all` runs `make quickstart` on the first run, which takes about 5 minutes. Then it opens:

| UI | Address | Also on its own |
|---|---|---|
| Grafana: dashboards and traces | http://localhost:3300 | `make grafana`, or `make demo` with traffic |
| Temporal: every workflow and its history, payloads decrypted | http://localhost:8233 | `make temporal-ui` |
| Argo CD, if installed with `make argocd` | http://localhost:8090 | `make argocd-ui` |

Workflow data is [encrypted](docs/temporal/encryption.md): both commands also open the codec server on
http://localhost:8888, which the Temporal UI calls to decrypt it in your browser.

These commands reconnect when the cluster drops the connection, for example while a Pod is replaced.

Each step also has its own command, such as `make postgres` or `make temporal`. `make help` lists all of
them. The cluster uses about 4 GB of memory.

## How it works

A pathology report arrives over gRPC and starts a Temporal workflow:

```
upload → map → validate → match patient → commit → reconcile → notify navigator
```

```mermaid
flowchart LR
  sender([Sender]) -- gRPC --> intake[intake<br/>NestJS]
  intake -- "gRPC: which team?" --> router[router<br/>Go]
  intake -- starts a workflow --> temporal[Temporal]
  temporal <-- "tasks" --> worker[referral-worker<br/>TypeScript]
  worker -- saves the result --> postgres[(Postgres)]
  person([Reviewer]) -. "decides uncertain matches" .-> temporal
```

Failed steps are retried without losing progress, even if the worker is deleted halfway. Uncertain
patient matches [wait for a person](docs/temporal/human-review.md) to decide. Run `make demo-retry` to
see a recovery, or read [how retries work](docs/temporal/retries.md). New steps are
[versioned](docs/temporal/versioning.md), so workflows that are already running survive a deploy, and
report data is [encrypted](docs/temporal/encryption.md) before it reaches Temporal.

## How a change reaches the cluster

```mermaid
flowchart LR
  pr([Pull request]) --> ci[CI<br/>tests, buf and Atlas checks]
  pr -. "make preview" .-> preview[Preview next to dev<br/>Diverge]
  ci -- merge --> images[(Images on GHCR)]
  images -- "make promote:<br/>a second pull request" --> main[(main branch)]
  main -- "pulled by" --> argocd[Argo CD]
  argocd --> services[Services]
  argocd --> migrations[Migrations<br/>Atlas operator]
  argocd --> platform[Temporal, Postgres,<br/>monitoring]
```

| You want to | Command | Guide |
|---|---|---|
| Create a service that passes CI from the start | `make new-service name=notifier` | [New service](docs/platform/new-service.md) |
| Run your working copy | `make deploy name=notifier` | [Shared chart](docs/platform/service-chart.md) |
| Try a pull request next to dev, before merging | `make previews`, then `make preview PR=7` | [Previews](docs/platform/previews.md) |
| Release what CI built | `make promote` | [Publishing](docs/platform/publishing.md) |
| Let the cluster follow Git | `make argocd` | [GitOps](docs/platform/gitops.md) |
| Catch an unsafe schema change | `make migrations` | [Migrations](docs/database/migrations.md) |
| Catch a breaking contract change | `make contracts` | [Contracts](docs/contracts/protobuf.md) |

## Is it healthy?

| Question | Where to look |
|---|---|
| Does the pipeline work? | [Dashboard](docs/observability/dashboard.md): `make grafana` |
| What should I do about this alert? | [Alerts](docs/observability/alerts.md) |
| What happened to this one report? | [Trace](docs/observability/tracing.md), from the gRPC call to the last step |
| How many referrals arrive, and how fast? | [Results](docs/observability/analytics.md): `make analytics` |

To let someone else watch, see [the live demo](docs/observability/demo.md).

## New to Kubernetes?

These guides explain one thing each, with commands to try:
[Deployments, Services, ConfigMaps and Secrets](docs/kubernetes/hello-service.md),
[probes and limits](docs/kubernetes/health-and-resources.md),
[Postgres with an operator](docs/kubernetes/postgres.md),
[Jobs and CronJobs](docs/kubernetes/jobs.md) and
[environments with Kustomize](docs/kubernetes/environments.md).

## Repository layout

| Path | Purpose |
|---|---|
| `proto/` | [Protobuf contracts](docs/contracts/protobuf.md) |
| `services/` | [Intake](docs/contracts/intake.md) (NestJS), [router](docs/contracts/router.md) (Go) and the hello service |
| `workflows/` | Temporal worker |
| `db/` | [Atlas migrations](docs/database/migrations.md) |
| `.github/` | CI, including [image publishing](docs/platform/publishing.md) |
| `platform/` | Cluster config, the [shared Helm chart](docs/platform/service-chart.md), [monitoring](docs/observability/dashboard.md), [Argo CD](docs/platform/gitops.md) and [previews](docs/platform/previews.md) |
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
- [x] [#24](https://github.com/devpbeat/nestjs-grpc-platform/issues/24) Argo CD app-of-apps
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
- [x] [#33](https://github.com/devpbeat/nestjs-grpc-platform/issues/33) README: architecture, quickstart and demo

### Beyond the roadmap

- [x] [#80](https://github.com/devpbeat/nestjs-grpc-platform/issues/80) Version workflow changes so running workflows survive a deploy
- [x] [#81](https://github.com/devpbeat/nestjs-grpc-platform/issues/81) Encrypt workflow payloads so Temporal never stores report data
- [x] [#83](https://github.com/devpbeat/nestjs-grpc-platform/issues/83) Let the Temporal Web UI decrypt payloads through the codec server
