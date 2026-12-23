# Changing workflow code safely

Deploying new workflow code does not restart running workflows. The new worker picks them up and
**replays** their history through the new code. If the new code would have taken a different step,
the workflow stops with a nondeterminism error. Wrap such a change in `patched()`.

## Quick path

1. Wrap the new step: `if (patched('my-change')) { await newStep(); }`
2. Run `npm test` in `workflows/`. The replay test runs every recorded history through the new code.
3. If the change touches a path no recording covers, record one with the old code first (see
   [Record a history](#record-a-history)).

## Why a change can break a running workflow

A worker does not keep workflows in memory. When it gets a workflow, it runs the code from the start
and compares every step the code takes with what the history says happened:

| The code asks for | The history says | Result |
|---|---|---|
| Activity `matchPatient` | `matchPatient` was scheduled and returned X | Replay uses X and moves on |
| Activity `requestReview` | A timer started here | **Nondeterminism error**: the workflow is stuck |

That second row is real. Adding `requestReview` without a patch and replaying a workflow that was
waiting for review gives:

```
Nondeterminism error: Activity machine does not handle this event: HistoryEvent(id: 32, TimerStarted)
```

Reviews wait up to three days, and deploys happen more often than that. So this pipeline almost
always has workflows running when new code arrives.

## What needs a patch

| Change | Patch? | Why |
|---|---|---|
| The code inside an activity | No | Replay never runs activities. It reads their results from the history |
| Adding, removing or reordering activities, timers, signals sent or child workflows | **Yes** | The steps no longer line up with the history |
| A new branch that old workflows can reach | **Yes** | Same reason, once they reach it |
| A new workflow type | No | Nothing running uses it yet |

## How `patched()` works

```ts
if (patched(patches.requestReview)) {
  await requestReview(reportId, team);
}
```

- **A new workflow** gets `true`. Temporal writes a marker into its history, so later replays also get
  `true`.
- **A workflow replaying a history without the marker**, from before the patch, gets `false` and skips
  the new step, exactly as the old code did.

The patch IDs live in `patches` in `workflows/src/workflows.ts`, each with the issue that added it.

## Rolling back is not free

A patch protects old workflows from new code, not new workflows from old code. Rolling the worker
back while a workflow that took the new path is still running gives:

```
Nondeterminism error: Non-deprecated patch marker encountered for change request-review, but there is no corresponding change command!
```

The workflow is stuck, not lost: it stays `Running` and Temporal keeps retrying it. Deploying the
new code again lets it continue. Tried on the cluster: it finished about 30 seconds after the new
worker was back. So for workflow changes, roll **forward** with a fix instead of rolling back.

## When to remove a patch

A patch is temporary. It goes away in three deploys:

| Stage | Code | Deploy it when |
|---|---|---|
| 1. Patch | `if (patched(id)) { new } else { old }` | Now |
| 2. Deprecate | `deprecatePatch(id); new` | No workflow started before stage 1 is still running |
| 3. Remove | `new` | No workflow started before stage 2 is still running |

In stage 2 the old path is gone, but `deprecatePatch` still accepts histories that carry the marker.
Remove the recordings that only the old path could replay at the same time.

A workflow here runs for about four days at most: three for the review, plus the time its
activities may retry. To check before moving to the next stage:

```bash
source scripts/environment.sh && source scripts/temporal-cli.sh
temporal workflow list --query 'ExecutionStatus="Running" AND StartTime < "2026-12-24T00:00:00Z"'
```

## Record a history

The replay test in `workflows/test/replay.test.ts` runs every file in `workflows/test/histories/`
through the current code:

| Recording | Covers |
|---|---|
| `import-report.json` | A report that went through every step |
| `import-report-waiting-for-review.json` | A workflow stopped while waiting for review |

To cover a new path, record it **before** changing the code: run the workflow until the point you
care about, then save its history with `temporal workflow show --workflow-id <id> --output json`, or
`handle.fetchHistory()` in a test. A recording made with the new code proves nothing.

## The alternative: worker versioning

Temporal can also pin each workflow to the build that started it. Old builds keep running until
their workflows finish, and no patch is needed. The price is running several builds side by side and
tracking when each one can stop. Patching keeps one build and puts the history in the code. For a
pipeline whose workflows last days, not months, patching is the simpler choice.
