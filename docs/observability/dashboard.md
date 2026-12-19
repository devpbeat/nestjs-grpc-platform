# The pipeline dashboard

One page that answers: are reports arriving, and are they being processed?

## Quick path

```bash
make up           # adds the monitoring namespace to an existing cluster
make monitoring
make grafana      # http://localhost:3300, no login needed
make test-monitoring
```

## How to read it

Start at the top row. If everything there is green, stop.

| Row | Question | Look at |
|---|---|---|
| Top | Is anything wrong? | Intake failures, workers running, alerts firing |
| Intake | What do senders see? | `UNAVAILABLE` is our failure, `INVALID_ARGUMENT` is a report they must fix |
| Pipeline | Is work getting done? | Failed attempts are retried. Failed workflows need a person |
| Platform | Is something running out? | Memory by service, requests to Temporal |

**Do we need more workers?** Look at "Waiting for a free worker". It shows how long a step waits before
a worker picks it up. If it keeps rising while the steps themselves stay fast, add workers.

## How it works

1. Intake, the worker, Temporal and Postgres each serve numbers on a port named `metrics`.
2. One `PodMonitor` tells Prometheus to read that port on every Pod, every 10 seconds.
3. Grafana asks Prometheus and draws the panels.

A new service needs no change here. It only sets `metrics.enabled: true`, see
[the service chart](../platform/service-chart.md#metrics).

## Change the dashboard

Edit `platform/monitoring/dashboards/referral-pipeline.json` and run `make monitoring`. Grafana is
read-only on purpose: a change made in the browser would be lost and nobody would review it.

## What is left out

| Part | Why |
|---|---|
| Alertmanager | It sends notifications, and there is nobody to notify on a laptop. Alerts still show on the dashboard |
| Long-term storage | Prometheus keeps two days. Deleting its Pod deletes the data |
| Control plane metrics | kind does not expose them to Pods |
