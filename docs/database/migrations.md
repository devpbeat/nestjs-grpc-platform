# Database migrations

The pipeline's schema is a list of SQL files in `db/pipeline/migrations/`. Each change adds a file. CI
rejects files that would lose data or break the running version. The same checks run for every folder in
`db/`, such as the one of a [new service](../platform/new-service.md).

## Quick path

```bash
make migrations        # check the files, needs Docker only
make migrate           # apply them in the cluster
make test-migrate      # break a migration on a throwaway database and repair it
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
3. Add the file name to `db/pipeline/migrations/kustomization.yaml`. `make test` fails if you forget.
4. Run `make migrations`.

To rename or remove something, follow [expand and contract](expand-contract.md).

## What gets checked

| Check | Stops |
|---|---|
| Merged files are unchanged | Databases that differ because an old file was edited |
| Files match `atlas.sum` | Accidental edits, and two branches adding migrations at the same time |
| SQL runs on an empty Postgres | Mistakes in the SQL |
| No `IF EXISTS` or `IF NOT EXISTS` | Migrations that succeed without doing anything, see [ADR 0003](../adr/0003-atlas-for-schema-changes.md) |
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

## How migrations reach the cluster

The Atlas operator applies them. `make migrate` only hands over the files:

1. Kustomize packs the SQL files into a ConfigMap, with a hash of the content in its name.
2. The `AtlasMigration` resource points at that ConfigMap. A new migration changes the name, so it
   changes the resource.
3. The operator connects with the password from the `postgres-app` Secret and runs what is missing.
4. The resource becomes `Ready`. Only then does `make worker` deploy the new code.

## When a migration fails

The resource is not `Ready`, and its message holds the database error:

```bash
kubectl --context kind-paved-road -n dev get atlasmigration pipeline
kubectl --context kind-paved-road -n dev describe atlasmigration pipeline
```

For example: `relation "missing" does not exist`. The application keeps running the old version,
because the deploy stops here.

Postgres runs each file in a transaction, so a failed file leaves nothing behind. To recover:

| Situation | What to do |
|---|---|
| The file never ran anywhere | Correct it, update the checksums and run `make migrate` again |
| It ran in another environment | Leave it and add a new migration that repairs the result |
| It cannot run in a transaction, such as `CREATE INDEX CONCURRENTLY` | Check the database by hand first, because part of it may have been applied |

`make migrations` refuses to change a file that is already on `main`. Correcting a merged file that
never succeeded anywhere is an exception to agree on in review.

## How Atlas knows what has run

It writes each applied version to its own table, `atlas_schema_revisions`, in the same database. A
second run finds nothing to do.
