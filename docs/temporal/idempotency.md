# Committing the same report twice is safe

Temporal may run an activity more than once. `commit` is written so that the second run changes
nothing.

## Quick path

```bash
make postgres
make temporal
make worker
make test-worker    # sends a report and checks that Postgres holds one row
```

## Why an activity can run twice

1. `commit` writes the row to Postgres.
2. The worker dies, or the network fails, before it reports success.
3. Temporal only sees an attempt that never finished, so it starts another one.

Temporal cannot know whether the write happened. This is called at-least-once execution.

## How the second run becomes harmless

| Part | Role |
|---|---|
| `report_id` is the primary key | Postgres itself refuses a second row |
| `INSERT ... ON CONFLICT DO UPDATE` | Inserts or updates in one statement, so two attempts at the same time are safe |
| `RETURNING record_id` | Every attempt gets the same record ID |

Checking first with `SELECT` and then inserting would not be safe: two attempts could both find
nothing and both insert.

## The replay test

`workflows/test/replay.test.ts` runs the current workflow code against a history recorded from a real
run. It fails when a change would break workflows that are already running, for example when two steps
swap places.

If it fails, do not replace the recording. Use Temporal's `patched` function so that old workflows
keep the old path and new ones take the new path.
