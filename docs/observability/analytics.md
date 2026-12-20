# Volume and time to navigation

A second dashboard answers two questions from the pipeline's own results: how many referrals arrive for
each primary site, and how long until a navigator knows about them.

## Quick path

```bash
make postgres temporal worker monitoring   # if they are not running yet
make analytics        # let Grafana read the aggregates
make grafana          # http://localhost:3300/d/referral-analytics
make test-analytics   # check the numbers and what a visitor can do
```

![The analytics dashboard: totals, volume and median time by primary site, and a table with all numbers](analytics.png)

## What the numbers mean

| Number | Meaning |
|---|---|
| Referrals | Reports stored by `commit`. The database calls the primary site `body_site` |
| Time to navigation | From `received_at`, when Temporal accepted the report, to `notified_at`, when the notify step finished |
| Not told yet | Stored, but the notify step has not finished |
| Time unknown | Stored before both moments were recorded |
| other | All sites with fewer than five referrals, because a small group would show single reports |

- **Nothing is guessed.** Old rows have no `received_at`. They count as volume and never as time.
- **Steps are stubs**, so most times here are a few seconds. A match that waits for a
  [person](../temporal/human-review.md) takes as long as that person does.
- **Rejected and failed reports are missing.** Only `commit` writes a row.
- **A report sent again after its review expired** starts a new workflow, and its time starts there too.

## Why loading twice does not count twice

| Part | Role |
|---|---|
| `report_id` is the primary key | One report is one row, see [idempotency](../temporal/idempotency.md) |
| `received_at` is only written by the first insert | Sending a report again does not make it look faster |
| `notified_at` is only written when empty | A repeated notification keeps the first time |
| The aggregate is a view | There is no second copy that could be loaded twice |

## Why Postgres and Grafana

Both already run, and the data is small. The measurements are below, and
[ADR 0004](../adr/0004-when-an-olap-engine-is-worth-it.md) says when that would change.

| Option | Extra memory | Source |
|---|---|---|
| Postgres and Grafana | About 60 MB in use (Grafana from 384 to 403 MB, Postgres from 76 to 116 MB) | Measured once on this cluster. Both also go up and down by tens of MB on their own |
| Apache Doris | At least 24 GB: 8 GB for the frontend, 16 GB for the backend | [Documented minimum](https://doris.apache.org/docs/install/preparation/env-checking) for tests. **Not measured:** it does not fit on the laptop |
| Superset | Not measured | It would be a second dashboard tool, with a web server and its own database |

How long the dashboard query takes, on a throwaway Postgres with the same 512 MB limit and two CPUs.
Other work ran on the same laptop, so read the times as orders of magnitude:

| Referrals | Table size | Both aggregates with exact median | Volume only |
|---|---|---|---|
| 1,000 | 0.2 MB | 5 ms | 0.4 ms |
| 10,000 | 2 MB | 27 ms | 2 ms |
| 100,000 | 19 MB | 0.2 s | 13 ms |
| 1 million | 201 MB | 2.3 s | 0.1 s |
| 3 million | 626 MB | 10.2 s | 0.6 s |

The dashboard asks seven such questions, two at a time, so expect it to reach its 5-second limit between
one and two million referrals. Nearly all of the time goes into the exact median, which sorts every value.

## What a visitor can do

Grafana needs no login and passes on **any** SQL, not only the queries on the dashboard. So the database
has to set the limits:

| A visitor tries to | What stops it |
|---|---|
| Read single referrals | The role `analytics_reader` may only read the view `analytics_by_body_site` |
| Write, or read files on the server | The role has no such rights |
| Fill the disk | No temporary tables or large objects, and 64 MB of temporary files for each query |
| Open another database | The role may only connect to `pipeline` |
| Use every connection | Three at most |
| Find the password | The operator generates it. It lives in Kubernetes Secrets, and Grafana does not show it |

`make test-analytics` tries these as an anonymous visitor.

**Two limits are weaker than they look.** Queries stop after 5 seconds, but a visitor can send
`SET statement_timeout = 0` first. And Postgres cannot limit the memory of one
query. We tried it on a throwaway Postgres with our 512 MB limit: one statement, from a role without any
rights, used up the memory and made the whole server restart.

That is fine on your own laptop. Before you share a public link with strangers, remove the access:

```bash
kubectl --context kind-paved-road -n monitoring delete secret grafana-pipeline-dev
kubectl --context kind-paved-road -n dev patch databaserole analytics-reader --type merge -p '{"spec":{"login":false}}'
```

`make analytics` brings it back. A permanent public dashboard should not offer SQL at all. CloudNativePG
can publish the same aggregates as Prometheus metrics instead.

## Change the aggregates

1. Add a migration with `CREATE OR REPLACE VIEW`, see [migrations](../database/migrations.md).
2. If you drop and create the view instead, run `make analytics` again: the read permission goes with it.
3. To rename or drop a column that the view reads, change the view first. Postgres refuses otherwise.
