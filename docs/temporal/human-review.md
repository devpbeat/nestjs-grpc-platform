# Human review of uncertain matches

When the pipeline is not sure which patient a report belongs to, the workflow waits for a person. It
can wait for days without using a thread, a connection or a database lock.

## Quick path

```bash
make worker
make test-review    # sends two uncertain reports, approves one and rejects the other
```

Settle a waiting report yourself:

```bash
make review REPORT=<reportId> DECISION=approve
```

## Outcomes

| What happens | Workflow | Stored in Postgres | Can be sent again |
|---|---|---|---|
| Approved | Finishes as `imported` | Yes | No |
| Rejected | Finishes as `rejected` | No | No |
| Nobody answers in 3 days | **Fails** with `ReviewTimeout` | No | Yes |

A timeout fails on purpose. If the workflow finished quietly, a forgotten referral would look the same
as a handled one.

## How it works

| Temporal feature | Used for |
|---|---|
| Activity `requestReview` | Asks the navigator team to decide. A stub for now |
| Signal `review` | Sends the decision into the running workflow |
| Query `progress` | Reads the current step and review state without changing anything |
| `condition` with a timeout | Waits for the decision or for 3 days, whichever comes first |

The 3 days are a timer on the Temporal server. If the worker restarts or is upgraded, the timer keeps
running and the decision is not lost.

Workflows that were already waiting when `requestReview` was added skip it: it is
[versioned](versioning.md) with `patched()`.

Only the first valid decision counts. Decisions that arrive before the review starts are ignored.

## When a match needs review

A match needs review when its confidence is below `MATCH_REVIEW_THRESHOLD`, 0.8 by default. The stub
gives 0.5 to a report without a birth date and 1 to all others.

The `matchPatient` activity makes this comparison, not the workflow. If the workflow read the
setting, changing it would break the replay of workflows that are already running.

## Limits of this version

- `make review` always sends `local-user` as the reviewer. There is no login yet.
- The reviewer is recorded in the event history, not in Postgres.
