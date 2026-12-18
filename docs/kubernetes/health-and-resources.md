# Health and resources: what happens when a Pod fails

Kubernetes reacts differently to a Pod that is busy, stuck or using too much memory. This page shows
each reaction and how to reproduce it.

## Quick path

```bash
make postgres         # the service needs its database Secret to start
make hello            # deploy the healthy service
make demo-failures    # break disposable copies and watch Kubernetes react
```

Run one case with `./scripts/demo-failures.sh readiness`, `liveness` or `memory`. The real service is
not touched.

## What each failure does

| Failure | What Kubernetes does | Observed |
|---|---|---|
| Readiness probe fails | Stops sending traffic to the Pod and leaves it running | `ready=false`, 0 restarts |
| Liveness probe fails 3 times | Restarts the container | Restart count rises |
| Memory goes over the limit | The kernel kills the container, then it restarts | `OOMKilled`, exit code 137 |

Exit code 137 is 128 + 9: the process received signal 9, `SIGKILL`.

## Two probes, two questions

| Probe | Question | Path |
|---|---|---|
| Readiness | Should this Pod receive traffic right now? | `/health/ready` |
| Liveness | Is this process beyond recovery without a restart? | `/health/live` |

**The liveness probe must not check dependencies.** If it checked the database, a short database
outage would restart every Pod at once. The restarts would not fix the database, and the service
would take longer to recover.

## Requests and limits

| Setting | Value | Used for |
|---|---|---|
| CPU request | `50m` | Choosing a node, and the share of CPU when the node is busy |
| Memory request | `64Mi` | Choosing a node |
| Memory limit | `128Mi` | Hard cap: going over it kills the container |
| CPU limit | Not set | It would throttle the service even when the node has idle CPU |

Because the requests are lower than the limits, the Pod gets the `Burstable` quality of service
class. When a node runs out of memory, Pods using more than they requested are evicted first.

## Stopping cleanly

When a Pod is deleted, Kubernetes removes it from the Service and stops the container at the same
time. Traffic can still arrive for a moment. The `preStop` sleep keeps the service answering for 5
seconds, then it receives `SIGTERM`, finishes open requests and exits.
