# The shared service chart

Every service deploys with one Helm chart, `platform/charts/service`. A service only writes down what
is special about it. The router needs 17 lines instead of 67.

## Quick path

For a new service, `make new-service name=example` [does all of this](new-service.md). By hand:

1. Create `deploy/values.yaml` in the folder of the service:

   ```yaml
   image:
     repository: paved-road/example
   config:
     LOG_LEVEL: info
   ```
2. Deploy it: `make deploy name=example`
3. Run `make test` to check it against the chart's rules.

Settings for one environment go into `deploy/values-preview.yaml` next to it.

## What you get without asking

| Default | Why |
|---|---|
| Not root, read-only file system, no extra privileges | Limits what an attacker can do |
| No Kubernetes API token | Services here do not call the API |
| Readiness and liveness probes | A broken version never receives traffic |
| CPU and memory requests, and a memory limit | One service cannot starve the others |
| 5 seconds to drain before stopping | No failed requests during a deploy |
| New Pods when the config changes | A change cannot go unnoticed |

## Metrics

Set `metrics.enabled: true` and serve Prometheus metrics at `/metrics` on the port in `METRICS_PORT`.
The chart gives the Pod a port named `metrics`. Temporal and Postgres use the same name, so Prometheus
can find every target with one rule.

Keep labels to values from a short, fixed list, such as a status code. A report ID as a label would
create a new time series for every report.

## What you can change

All options are in `platform/charts/service/values.yaml`, with comments. The most common are
`replicas`, `port`, `probes`, `config`, `env` and `resources`.

Some things cannot be turned off: the security settings, the readiness probe and the memory limit.
A service that really needs something else can bring its own manifests.

## Mistakes it catches

The chart has a schema, so these fail before anything reaches the cluster:

- A misspelled setting, such as `replica` instead of `replicas`
- A missing image tag, or the tag `latest`
- A missing memory limit

## Image tags

The tag is made from the content of the image. Deploying the same code twice gives the same tag, so
nothing restarts. It also shows exactly which build is running.

This relies on two things: the build record with its timestamp is turned off (`--provenance=false`),
and Docker still has the build in its cache. After clearing the cache, expect one new tag.

This is for local deploys. Images that CI publishes are tagged with the commit: see
[publishing](publishing.md).

## Keeping the chart small

A shared chart becomes hard to maintain when every team adds an option. Before adding one, ask:

1. Do at least two services need it?
2. Can `env` or `config` already do it?
3. Would a different default be better for everyone?
