# GitOps with Argo CD

With Argo CD, the cluster follows the `main` branch. Merging a change deploys it, and a change made by
hand is undone. Nobody runs `kubectl apply`.

It is optional. Without it, the `make` commands deploy as before.

## Quick path

```bash
make postgres temporal monitoring hello   # creates the databases, and passwords that must stay out of Git
make argocd                               # install Argo CD and hand over what is running
make argocd-ui                            # look around on http://localhost:8090
make test-argocd                          # check that it works
```

Every service needs a released image first: see [publishing](publishing.md).

The UI needs no password and is read-only. Changes go through Git.

## How a change arrives

1. You merge a pull request.
2. Argo CD looks at `main` every 2 to 3 minutes and finds the new commit.
3. It compares Git with the cluster and applies the difference.

For new code that is two merges: the change itself, and the release that `make promote` opens.

## What it manages

One application, `root`, is applied by hand. It manages all others, which are listed in
`platform/argocd/apps/values.yaml`. Each wave starts when the one before it is in sync with Git and healthy.

| Wave | Applications | Why in this order |
|---|---|---|
| 0 | `postgres`, `temporal-postgres`, `atlas-operator` | Everything else stores data |
| 1 | `temporal`, `monitoring`, `pipeline-migrations` | The worker needs Temporal and the tables |
| 2 | `hello`, `router`, `referral-worker`, `monitoring-config` | Intake calls these |
| 3 | `intake` | Accepts reports once they can be processed |

Only `dev` is managed. Three things stay outside:

- **Namespaces**, because deleting one deletes all its data
- **The Postgres operator**, which `make postgres` installs
- **The definitions of the Prometheus resources**, which `make monitoring` installs. They are so large
  that Argo CD ran out of memory comparing them.

The waves apply when Argo CD sets up the cluster. After that, each application follows Git on its own.
A schema change still arrives before the code that needs it: migrations apply when you merge them, and
code only with the next release.

## Add a service

After the first release of the service, add one line to `services` in
`platform/argocd/apps/values.yaml`:

```yaml
- { name: notifier, folder: services/notifier, wave: 2, database: notifier }
```

Leave out `database` if there is no folder for it in `db/`. This line is a deliberate step: it decides
that a service runs in the cluster. Without a released image it would fail and hold back later waves.

## Work on your own version

Argo CD would undo a local deploy within seconds. So `make worker`, `make router`, `make intake`,
`make hello` and `make deploy` first pause it for that one service. When you are done:

```bash
make resume
```

This puts every service back to the version in Git. To change something else by hand, such as Temporal,
run `make pause APP=temporal` first.

The demos and tests need no pause. They only add an environment variable, and Argo CD does not touch
settings that Git says nothing about. That is also a limit to know: an extra variable added by hand is
not reported as a difference.

On a managed cluster, local deploys need Helm 4.

## Your data is safe

- Taking over existing releases changes nothing in them, so Postgres and Temporal do not restart.
- Platform applications never delete anything. If a file disappears from Git, the database stays.
- Deleting an application in Argo CD does not delete what it manages.
- For services, objects that disappear from the chart are deleted. Services hold no data.

## When something is wrong

| You see | Do this |
|---|---|
| `OutOfSync` for more than a few minutes | Open the application in the UI and read the error |
| `image.tag` is missing | Release the service with `make promote` |
| `ImagePullBackOff` | Check on GitHub that the package is public |
| A service ignores Git | It is paused. Run `make resume` |
| A later wave does not start | An application in an earlier wave is not healthy |

## Remove it

```bash
make argocd-remove
```

Everything keeps running, and the other `make` commands work as before. Use this command instead of
`helm uninstall`. Kubernetes remembers that Argo CD set the fields of every object, and Helm would
refuse to change them. The command clears that record.
