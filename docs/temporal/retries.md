# Retries: a failing step does not lose progress

When a step fails, Temporal retries that step only. Finished steps are not repeated, even when the
worker that ran them is gone.

![Temporal Web UI showing the match step being retried until the workflow completes](retry.gif)

## Quick path

```bash
make postgres
make temporal
make worker
make demo-retry
```

The demo makes the first 4 attempts of `matchPatient` fail and deletes the worker Pod during the
retries. Observed result:

| Step | Attempts |
|---|---|
| `upload`, `map`, `validate` | 1 each, on the first worker |
| `matchPatient` | 5, across two workers |
| `commit`, `reconcile`, `notifyNavigator` | 1 each, on the second worker |

## Why it survives losing the worker

The attempt count and the results of finished steps are stored by the Temporal server, not by the
worker. A new worker receives the history, replays the workflow to the same point and continues.

## The policies

| Steps | One attempt | All attempts | Reason |
|---|---|---|---|
| `map`, `validate` | 5 s | 3 attempts | Local work: waiting does not help |
| `upload`, `commit`, `reconcile` | 30 s | 1 hour | Our own storage: short outages |
| `matchPatient` | 10 s | 1 day | Another team's system: long outages |
| `notifyNavigator` | 10 s | 5 attempts | A late notification is worth little |

Waiting time doubles after each failure, up to a maximum. This gives a struggling system room to
recover.

## Errors that should not be retried

A missing `primarySite` will still be missing next time. `validate` throws a non-retryable
`ValidationError`, so the workflow fails at once instead of wasting attempts.

## Try it yourself

`MATCH_FAILURES=N` makes the first N attempts of every match fail. It is for demos only:

```bash
kubectl --context kind-paved-road -n dev set env deployment/referral-worker MATCH_FAILURES=3
make referral
kubectl --context kind-paved-road -n dev set env deployment/referral-worker MATCH_FAILURES-
```
