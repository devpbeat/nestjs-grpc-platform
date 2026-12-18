# Renaming a column without downtime

The column `primary_site` becomes `body_site`. A single `RENAME` would break the running version the
moment it ran, so the change is split into three deploys.

## Why one step is not enough

During a deploy, two versions of the code run at the same time. After a rollback, the old code runs
against the new schema. So every schema has to work with **two versions**: the new one and the one
before it.

## The three steps

| Step | Schema | Code | Status |
|---|---|---|---|
| 1. Expand | Add `body_site`, optional | Writes both columns | Done |
| 2. Migrate | Fill `body_site` in old rows and make it required. `primary_site` becomes optional. | Uses only `body_site` | Next |
| 3. Contract | Drop `primary_site` | No change | After that |

Each step is its own pull request and its own deploy. A step may only be merged when the one before it
runs everywhere.

## Why the code writes both columns in step 1

If it did not, rows written between the backfill in step 2 and the end of that deploy would have no
`body_site`. Because step 1 already fills both, step 2 only has to repair rows that are older than
step 1.

## How it is checked

`workflows/test/compatibility.test.ts` runs the SQL of the previous version against the new schema.
