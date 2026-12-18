# Postgres through an operator

CloudNativePG runs Postgres from one short resource, `platform/postgres/cluster.yaml`. The operator
creates the Pod, storage, Services and credentials, and repairs them when something breaks.

## Quick path

```bash
make postgres         # install the operator and create the database in dev
make hello            # deploy the service that uses it
make test-postgres    # delete the Postgres Pod and check the data is still there
```

## What the operator creates

| Object | Name | Purpose |
|---|---|---|
| Pod | `postgres-1` | Runs Postgres |
| PersistentVolumeClaim | `postgres-1` | Keeps the data when the Pod is replaced |
| Service | `postgres-rw` | Always points at the primary |
| Services | `postgres-ro`, `postgres-r` | Replicas only, or any instance |
| Secret | `postgres-app` | User, password and a ready-made `uri` |

The hello service reads `uri` from `postgres-app` as `DATABASE_URL`. Nobody types or stores the
password.

## How the operator works

1. Installing it adds a new resource type, `Cluster`, through a CustomResourceDefinition.
2. Its controller watches `Cluster` objects and compares them with what is running.
3. When they differ, it acts: it creates a Pod, promotes a replica or updates a Secret.

This compare-and-act loop is called reconciliation. Built-in controllers such as Deployment work the
same way. An operator adds knowledge about one system, in this case Postgres.

## Limits of this setup

- **One instance means no failover.** The service returns 503 on `/visits` until the Pod is back.
- **Storage is on the kind node.** `make down` deletes it.
- **No backups are configured.**
- **Initial SQL runs once.** `postInitApplicationSQL` only runs when the database is created.
  Schema changes will move to versioned migrations in issue 19.
