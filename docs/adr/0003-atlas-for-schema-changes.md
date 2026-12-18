# ADR 0003: Manage the schema with Atlas instead of Liquibase

- **Status:** accepted
- **Date:** 2026-12-18

## Decision

Database changes are plain SQL files managed by Atlas: the free Community Edition for checks in CI,
and the Atlas operator to apply them.

## Context

We need to review schema changes like code, stop unsafe ones before they are merged and apply them as
part of a deploy. Everything must be free to use.

## A migration that succeeds without doing anything

This is the failure we most want to avoid. We reproduced it with Liquibase 5.0.5. The change should
only run if the table exists, but the table name has a typo:

```sql
--changeset demo:2
--preconditions onFail:MARK_RAN
--precondition-sql-check expectedResult:1 SELECT count(*) FROM information_schema.columns
  WHERE table_name = 'referal' AND column_name = 'primary_site'
ALTER TABLE referrals ADD COLUMN body_site text;
```

| What we checked | Result |
|---|---|
| `liquibase update` | "Update has been successful", exit code 0 |
| `liquibase status` | "is up to date" |
| `liquibase validate` | "No validation errors found" |
| The column `body_site` | **Does not exist** |

The change is recorded as `MARK_RAN`, so it will not run later either. The first sign of trouble is
the application failing in production. `onFail:HALT`, the default, would have stopped the update.

## Does Atlas catch it?

Partly. We tried the same typo in two forms:

| Migration | Atlas lint |
|---|---|
| `ALTER TABLE referal ADD COLUMN ...` | **Fails:** `relation "referal" does not exist` |
| `ALTER TABLE IF EXISTS referal ADD COLUMN ...` | **Passes**, although it does nothing |

Atlas has no preconditions in the Community Edition, so the simple form fails loudly on the temporary
database. `IF EXISTS` brings the same silent behaviour back. `make migrations` therefore rejects
`IF EXISTS` and `IF NOT EXISTS` in new migrations.

Versioned migrations do not need these guards. Each one runs once, in order, on a known schema. If
the schema is not what we expect, we want to know.

## Comparison

| Topic | Atlas | Liquibase |
|---|---|---|
| Change format | Plain SQL | SQL, XML, YAML or JSON |
| Finds destructive changes | Yes, in the free Community Edition | Policy checks are a paid feature |
| Detects edited files | `atlas.sum` | A checksum for each change |
| Kubernetes | Operator with a status on the resource | Usually a Job or an init container |
| Rollback scripts | Not used here: we fix forward | Supported for each change |
| Databases | The common ones | Many more |
| Runtime | One binary | Java, plus a driver for each database |

## What our checks do not catch

- **Long locks.** `CREATE INDEX` without `CONCURRENTLY` passed the lint. On a large table it would
  block writes.
- **Wrong data.** A backfill that copies the wrong column is valid SQL.
- **Differences from production.** The lint runs on an empty database.

These need a review, tests such as `workflows/test/backfill.test.ts`, or realistic data.

## Consequences

**We gain** checks that understand the schema, plain SQL in reviews and a visible status in the
cluster.

**We pay:**

- **Two editions.** The official Atlas build needs a paid plan for `migrate lint` since version 0.38.
  We must stay on the Community Edition in CI.
- **Features behind the paid plan.** If lint moved there completely, we would need another linter. The
  migrations themselves are plain SQL and would not change.
- **One more operator** with access to database passwords.

## When Liquibase is the better choice

- The organisation already uses it, and people know its rules.
- The same changes must run on several different databases.
- Every change needs a written rollback, for example because of an audit.
