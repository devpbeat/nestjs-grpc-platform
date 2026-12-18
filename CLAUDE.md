# CLAUDE.md: paved-road (Platform Engineering portfolio)

## What this project is
A local-first, free-tier "paved road" platform that runs a **synthetic oncology referral pipeline**
on Kubernetes. It is a portfolio repo showing platform-engineering thinking: golden paths,
self-service, guardrails in CI, typed contracts, GitOps.

Priority order: Kubernetes and Temporal before everything else.

## Hard rules
- **Synthetic data only.** Use Synthea (https://github.com/synthetichealth/synthea) FHIR output.
  Never use real patient data, and never copy code, configs, names or data from any employer or
  client project. Patterns may be inspired by past experience;
  code is written fresh here.
- **Free and local.** Everything must run on a laptop with `kind` (or `k3d`) and free GitHub Actions.
  No paid SaaS. Cloud deploys are optional and must stay inside a free tier.
- **Teach while building.** In every PR description, add a short "Concepts" section explaining each new K8s object / Temporal concept in
  2-3 lines, and one review question about it with a good answer.
- **One issue = one PR.** Small PRs (~400 changed lines max). Reference the issue (`Closes #N`).
  Conventional commits (`feat:`, `fix:`, `chore:`, `docs:`, `ci:`).
- Never push to `main` directly. Never commit secrets; use `.env.example` + Kubernetes Secrets.
- Prefer boring, documented defaults over clever abstractions. Thin abstractions, escape hatches.

## Stack
| Area | Tool |
|---|---|
| Cluster | kind (local), Helm, Kustomize |
| Postgres | CloudNativePG operator |
| Workflows | Temporal OSS (Helm chart or `temporal server start-dev` for local loop), TypeScript SDK |
| Contracts | Protobuf + buf (lint + breaking-change detection), gRPC |
| Services | NestJS gRPC (`intake`), optional Go gRPC (`router`) |
| Schema | Atlas (versioned migrations, `atlas migrate lint` in CI), Atlas Kubernetes Operator |
| GitOps | Argo CD (app-of-apps) |
| Previews | Diverge (per-PR environments) |
| Observability | OpenTelemetry, Prometheus, Grafana |
| Analytics (optional) | Apache Doris single node, or Postgres + Superset if RAM is tight |
| Source system (optional) | HAPI FHIR server loaded with Synthea bundles |
| Dev loop | Makefile (`make up`, `make down`, `make test`), optionally Tilt |

## Target repo layout
```
nestjs-grpc-platform/
├── proto/              # .proto files + buf.yaml
├── services/
│   ├── intake-nest/    # NestJS gRPC: receives reports, starts workflows
│   └── router-go/      # optional Go gRPC service
├── workflows/          # Temporal worker (TypeScript)
├── db/                 # Atlas: one folder per database + atlas.hcl envs
├── platform/
│   ├── kind/           # cluster config
│   ├── charts/         # shared Helm chart for all services
│   ├── argocd/         # app-of-apps
│   └── diverge/        # preview config (.diverge.yaml)
├── templates/          # scaffolding for `make new-service`
├── data/               # Synthea generation scripts (output gitignored)
├── docs/adr/           # Architecture Decision Records
└── Makefile
```

## The pipeline (domain)
A pathology report arrives → `intake` (gRPC) validates the envelope and starts a Temporal workflow:
`upload → map → validate → match patient → commit → reconcile → notify navigator`.
- Each step is an **activity** with its own retry policy; activities are **idempotent** (keyed by report ID).
- Low-confidence matches pause for **human review** via a Temporal **signal**, with a timeout.
- Failure injection: an env flag makes `match` fail N times, to demo retries and durable state.
- Results land in Postgres; aggregates feed the analytics milestone.

## Roadmap (create these as GitHub milestones + issues)

### M0: Bootstrap
1. Repo skeleton, README stub, `.gitignore`, `.env.example`, Makefile with `up/down/test` targets.
2. kind cluster config + `make up` creates the cluster and a namespace per environment.
3. Synthea script: generate ~200 synthetic patients as FHIR bundles into `data/` (gitignored).

### M1: Kubernetes fundamentals (priority)
4. Deploy a hello service with Deployment, Service, ConfigMap, Secret; document each object.
5. Readiness/liveness probes, resource requests/limits; document what happens when they fail.
6. CloudNativePG Postgres cluster; app connects via generated Secret.
7. A Kubernetes Job (one-off) and CronJob (scheduled) example.
8. Kustomize overlays for `dev` and `preview`; doc: Helm vs Kustomize.

### M2: Temporal (priority)
9. Temporal in the cluster (Helm) + Web UI reachable via port-forward.
10. TypeScript worker with the import workflow and stub activities.
11. Retry policies per activity + failure injection; README GIF showing a retry in the Web UI.
12. Idempotent `commit` activity (upsert keyed by report ID); test replaying the workflow.
13. Human-review signal with timeout; query to read workflow state.
14. ADR: "Why Temporal over a Celery-style task chain".

### M3: Contracts
15. `proto/` with `IntakeService` + buf config; `buf lint` and `buf breaking` in CI.
16. NestJS gRPC `intake` service that starts the workflow; integration test.
17. (Optional) Go `router` service consuming the same proto.
18. ADR: "gRPC + Protobuf vs REST/JSON for internal services".

### M4: Schema as code
19. Atlas versioned migrations for the pipeline DB; `atlas migrate lint` in CI.
20. Atlas Kubernetes Operator applies migrations on deploy.
21. Expand/contract demo: add a column, migrate consumers, drop the old one in a later PR.
22. ADR: "Atlas vs Liquibase", including a silent-precondition failure mode a linter catches.

### M5: GitOps
23. Shared Helm chart used by every service.
24. Argo CD app-of-apps syncing `platform/` and `services/`.
25. CI pipeline: build images, run tests, push to GHCR, bump image tag in Git.

### M6: Previews
26. Diverge installed; `.diverge.yaml` for intake + worker; per-PR preview with header routing.
27. Per-preview database schema with Atlas migrations.

### M7: Observability
28. OpenTelemetry traces from intake → workflow → activities.
29. Prometheus + Grafana with Temporal and service dashboards.

### M8: Analytics (optional)
30. Aggregates (time-to-navigation, volume by primary site) into Doris or Postgres + Superset.
31. ADR: "When an OLAP engine is worth it vs Postgres".

### M9: Paved road
32. `make new-service name=x` scaffolds a service with chart, CI, proto stub, migrations folder.
33. README: architecture diagram, 5-minute quickstart, demo GIF, links to ADRs.

## Bootstrapping the tracker
When asked to "bootstrap the tracker", use the `gh` CLI to:
1. Create labels: `k8s`, `temporal`, `grpc`, `atlas`, `gitops`, `diverge`, `observability`,
   `analytics`, `docs`, `priority`.
2. Create milestones M0-M9 with the names above.
3. Create one issue per numbered item, assigned to its milestone, labelled, with a body containing:
   **Goal**, **Acceptance criteria** (3-5 checkboxes), **Concepts to learn**, **Review question**.
   Mark M1 and M2 issues `priority`.
Show the list of issues before creating them and wait for confirmation.

## Working loop
- Pick the lowest-numbered open issue unless told otherwise.
- Before coding, restate the goal and acceptance criteria in 3 lines.
- After merging, update the README roadmap checklist.
