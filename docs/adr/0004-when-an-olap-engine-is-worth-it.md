# ADR 0004: Keep analytics in Postgres until a signal says otherwise

- **Status:** accepted
- **Date:** 2026-12-19

## Decision

Aggregates are views in the pipeline's Postgres, shown by the Grafana that already runs. We add an
engine for analytics (OLAP), such as Apache Doris, when one of the signals below appears.

## Context

Two questions need an answer: how many referrals arrive for each primary site, and how long until a
navigator knows about them. The whole platform has to run on a laptop.

Postgres stores rows. Reading one referral is fast, because all its columns are together. An aggregate
needs two or three columns of every row, but Postgres still reads the complete rows. A columnar engine
reads only those columns, and similar values next to each other compress well.

## What we measured

A throwaway Postgres 18 with the limit of our cluster (512 MB of memory) and two CPUs, filled with
generated rows. Each time is the median of five runs. The cluster and other work ran on the same
laptop, so read them as orders of magnitude.

| Referrals | Table size | Both aggregates with exact median | Volume only |
|---|---|---|---|
| 1,000 | 0.2 MB | 5 ms | 0.4 ms |
| 10,000 | 2 MB | 27 ms | 2 ms |
| 100,000 | 19 MB | 0.2 s | 13 ms |
| 1 million | 201 MB | 2.3 s | 0.1 s |
| 3 million | 626 MB | 10.2 s | 0.6 s |

At 3 million rows:

| What we tried | Result |
|---|---|
| Reading a materialized view | About 1 ms, instead of 10 s |
| Refreshing it | 10 to 12 s |
| 64 MB of `work_mem` instead of 4 MB | 9.4 s instead of 10.2 s, so hardly any help |
| Saving rows while two reports run | 1.1 ms each on average, instead of 0.4 ms |

The slow part is the **exact median**. It sorts every value, and the sort alone wrote 125 MB to disk.
Counting the same rows took 0.6 s. A columnar engine reads less, but an exact median stays expensive
there too.

| Memory | Amount | Source |
|---|---|---|
| Postgres and Grafana, extra for analytics | About 60 MB in use (Grafana from 384 to 403 MB, Postgres from 76 to 116 MB) | Measured once on the cluster. Both also vary by tens of MB on their own |
| Apache Doris | At least 24 GB (8 frontend, 16 backend) | [Documented minimum](https://doris.apache.org/docs/install/preparation/env-checking) for tests, not measured |

**What we did not measure:** Doris itself. Docker has 8 GB on this laptop, a third of the documented
minimum. We expect it to answer large aggregates much faster, but we have no number of our own.

## What to try in Postgres first

| Step | Helps when | Price |
|---|---|---|
| A materialized view | The same aggregate is read often | Numbers are as old as the last refresh |
| An approximate median, from counts in time ranges | Nobody needs the exact value | A small error. It can be added up over days |
| More `work_mem` for the reporting role | Sorts go to disk. It hardly helped us | Memory for each query |
| A summary table, updated for each day | Old days never change | Code that must be idempotent |
| Partitions by month | Questions cover a recent period | More complex schema changes |
| A read replica | Reports slow down the pipeline | A second Postgres. Queries are not faster |

## Signals for switching

One is enough if the steps above did not solve it:

| Signal | Threshold | Where to look |
|---|---|---|
| Aggregates are too slow | Over 5 seconds, our statement timeout, for a question that cannot be prepared | The dashboard shows an error |
| Reports slow down the pipeline | p95 of `commit` doubles while reports run, even with a replica | "Time per step" on the pipeline dashboard |
| Refreshing takes too long | A refresh takes longer than the age that readers accept | Duration of the refresh |
| People ask new questions | Many filters over 100 million rows or more. No view can prepare for that | Requests to the team |
| Several sources | Reports join data from systems other than this database | Requests to the team |

The thresholds are our choice, not a law. Row count alone is not a signal.

## What an OLAP engine would cost

- **Memory:** three times what Docker has on this laptop, before any data is loaded.
- **Two more processes to run:** a frontend and a backend, each with storage, upgrades and alerts.
- **A copy of the data.** Something must load it, and a load that runs twice must not count twice. In
  Doris, a table with a unique key on `report_id` would do what our primary key does now.
- **Delay.** The copy is always a little behind, and someone has to notice when it stops.
- **A second place to protect.** Access rules and deletions have to reach the copy too.
- **A second set of schema changes**, with other rules for what is safe.

## Alternatives

| Option | Why not now |
|---|---|
| Apache Doris | Cost above, for a table that Postgres reads in milliseconds |
| Superset on Postgres | Good for people who build their own charts. We have one fixed dashboard, and Grafana already runs |
| Aggregates as Prometheus metrics | No SQL for visitors, which is safer. But Prometheus keeps two days, and new questions need new metrics |
| An extension with columnar storage | Keeps one database, but needs a custom Postgres image |

## Consequences

**We gain** numbers that are never behind, no second copy and nothing new to operate.

**We pay:**

- **Every dashboard load reads the whole table.** The time grows with the number of rows.
- **Reports and the pipeline share one Postgres.** A heavy query can slow down or even restart it, see
  [what a visitor can do](../observability/analytics.md#what-a-visitor-can-do).
- **Schema changes get a new dependency.** A column that the view reads cannot simply be dropped.
