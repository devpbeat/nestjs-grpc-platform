# The referral pipeline

One pathology report becomes one Temporal workflow. Each step is an activity.

## Quick path

```bash
make postgres
make temporal
make worker
make referral      # send one synthetic report
make temporal-ui   # see it at http://localhost:8233, in the referrals-dev namespace
```

## The steps

| Step | Purpose |
|---|---|
| `upload` | Store the original document |
| `map` | Convert the report into the pipeline's format |
| `validate` | Check the data before anything is written |
| `matchPatient` | Find the patient the report belongs to. An uncertain match [waits for a person](human-review.md). |
| `commit` | Write the result |
| `reconcile` | Check that the stored record matches |
| `notifyNavigator` | Tell the patient navigator |

`commit` writes to Postgres and is [safe to repeat](idempotency.md). `notifyNavigator` tells nobody yet, but it
records the moment for [the analytics dashboard](../observability/analytics.md). The other steps are stubs
for now: they return predictable values without storing anything.

See [retries](retries.md) for what happens when a step fails, and [versioning](versioning.md) before
adding or moving a step.

## Where the code lives

| File in `workflows/src/` | Runs in | Rule |
|---|---|---|
| `workflows.ts` | Temporal's sandbox | Must be deterministic |
| `activities.ts` | Plain Node.js | Can do anything, including network calls |
| `worker.ts` | Plain Node.js | Connects to Temporal and runs both |
| `encryption.ts`, `codec-server.ts` | Plain Node.js | [Encrypt every payload](encryption.md) before it reaches Temporal |

## Why workflow code must be deterministic

Temporal does not save a workflow's memory. It saves the event history: which activities ran and what
they returned. To restore a workflow, a worker runs the code again from the start and answers each
activity call from the history.

If the code took a different path the second time, the calls would not match the history and the
workflow would stop with an error. So a workflow must not call the network, read files or use
anything that can change between runs. Those belong in activities.

## One report, one workflow

The workflow ID is `referral-<reportId>`. Submitting the same report again is rejected, so a client
can retry safely without starting a second import. Only a report whose workflow failed can be sent
again.
