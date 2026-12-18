# Database migrations

The pipeline's schema is a list of SQL files in `db/pipeline/migrations/`. Each change adds a file. CI
rejects files that would lose data or break the running version.

## Quick path

```bash
make migrations        # check the files, needs Docker only
make migrate           # apply them in the cluster
make test-migrations   # show that unsafe changes are rejected
```

`make worker` also applies them before it deploys the new code.

## Add a change

1. Create `db/pipeline/migrations/<YYYYMMDDHHMMSS>_<what_it_does>.sql`.
2. Update the checksums:

   ```bash
   bash -c 'source scripts/atlas.sh; trap stop_dev_database EXIT; start_dev_database
     atlas "$PWD/db/pipeline" migrate hash --env ci'
   ```
3. Run `make migrations`.

## What gets checked

| Check | Stops |
|---|---|
| Merged files are unchanged | Databases that differ because an old file was edited |
| Files match `atlas.sum` | Accidental edits, and two branches adding migrations at the same time |
| SQL runs on an empty Postgres | Mistakes in the SQL |
| Lint | Dropping or renaming a column or table, or adding a required column without a default |

Atlas replays all migrations on a temporary Postgres to see what each new one does. It understands
the change instead of searching for words such as `DROP`.

## Which Atlas

Since version 0.38, the official build only runs `migrate lint` with a paid plan. This repository uses
the free **Community Edition**, pinned in `scripts/atlas.sh`.

The lint does not check how long a change locks a table. Adding an index to a large table still needs
a person to think about it.

## Versioned or declarative

| | Versioned (used here) | Declarative |
|---|---|---|
| You write | Each change | The final schema |
| The tool | Runs the files in order | Works out the change on its own |
| Review shows | The exact SQL that will run | The result, not the steps |
| Data changes | Part of the same file | Handled separately |

We use versioned migrations because the reviewer sees exactly what will run in production.

## How Atlas knows what has run

It writes each applied version to its own table, `atlas_schema_revisions`, in the same database. A
second run finds nothing to do.
