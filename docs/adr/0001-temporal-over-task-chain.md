# ADR 0001: Use Temporal instead of a task chain

- **Status:** accepted
- **Date:** 2026-12-18

## Decision

The referral pipeline runs as a Temporal workflow, not as a chain of tasks on a queue such as Celery
or BullMQ.

## Context

The pipeline has seven steps that depend on each other. It has three needs that shape this decision:

1. A failure in the middle must not repeat or lose finished steps.
2. Some reports wait up to 3 days for a person.
3. Someone must be able to see where a given report is and why it stopped.

## Comparison

| Need | Task chain | Temporal |
|---|---|---|
| State between steps | Passed in messages or kept in tables we design | Recorded by the server in the event history |
| Worker dies during a step | Depends on acknowledgement settings. The task may run again or be lost. | The step is retried after its timeout, and finished steps are kept |
| Retries | Set per task. What happens to the rest of the chain is ours to handle. | Set per activity, and the workflow simply continues |
| Waiting for a person | A status column, a scheduled check and code to resume | A signal and a timer in the workflow code |
| Seeing progress | Task status, plus the logging we add | Full history of each run in the Web UI |
| The whole process in code | Spread over tasks and callbacks | One function, read from top to bottom |

Both can run a step more than once, so steps must be safe to repeat in either case.

## Evidence from this repository

- `make demo-retry` deletes the worker while a step is failing. The workflow finishes on a new
  worker: the failing step took 5 attempts and the other six ran once.
- `make test-review` pauses a workflow for a person and continues after the decision. This needed no
  status table and no scheduled job.

## Consequences

**We gain** durable state, waits of any length and a full history without building them.

**We pay:**

- **More to operate.** Temporal adds five server components, a Web UI and its own database.
- **Rules for workflow code.** It must be deterministic, and changes have to stay compatible with
  workflows that are already running. The replay test guards this.
- **A new model to learn.** The team has to understand replay before changing a workflow safely.
- **Data in the history.** Inputs and results are stored by Temporal. With real patient data, that
  would require encrypting payloads or passing references only.

## Alternatives

| Option | Why not |
|---|---|
| Celery or BullMQ chain | Good at independent jobs, but we would have to build state, waiting and visibility ourselves |
| State machine in Postgres | No new infrastructure, but we would maintain our own retry, timer and recovery code |
| Services reacting to events | Loosely coupled, but no single place shows the state of one report |
| Managed workflow service | Less to operate, but the project must run locally and for free |

## When a task queue is the better choice

Use a queue when jobs are short, independent and easy to run again: sending an email, resizing an
image or refreshing a cache. Temporal adds cost without benefit there.

Reconsider this decision if the pipeline shrinks to one or two steps and no longer waits for people.
