# Preview a pull request

A preview runs the services that a pull request changed next to dev. A call with the header
`x-preview-env: pr-7` reaches the preview of pull request 7. Every other call reaches dev.

## Quick path

```bash
make previews            # once: install Diverge and a gateway
make preview PR=7        # build the pull request and deploy what it changed
make previews-sync       # remove the previews of closed pull requests
make previews-demo       # no pull request needed: run two previews, check them, remove them
```

Call a preview. Over gRPC, a header is called metadata:

```bash
kubectl --context kind-paved-road -n diverge-system port-forward service/traefik 8085:80 &
grpcurl -plaintext -H 'x-preview-env: pr-7' -import-path proto -proto referrals/intake/v1/intake.proto \
  -d '{}' localhost:8085 referrals.intake.v1.IntakeService/SubmitReport
```

`make preview-delete PR=7` removes one preview. `make previews-uninstall` removes all of them, Diverge
and the gateway. `make previews` installs them again.

## Who does what

| Part | Does |
|---|---|
| [Diverge](https://github.com/divergedev/diverge) 0.39.0 | Finds the changed services from `.diverge.yaml`. Copies the dev Deployment of each one, with the new image. Creates the Service and the route. Removes them all when its `Environment` object is deleted |
| Traefik | Receives the calls and follows the routes |
| `scripts/preview.sh` | Builds the images, picks the task queue, creates one `Environment` per service, compares previews with open pull requests |

The rest is shared: a preview uses the Postgres, Temporal, router and unchanged services of dev.

| The pull request changes | Runs in the preview | Task queue |
|---|---|---|
| Only intake | intake | `referrals`, so the dev worker does the work |
| The worker | The worker, and an intake that sends work to it | `referrals-pr-7` |
| Neither | Nothing | |

## Why the worker needs its own queue

Headers route calls. A Temporal worker receives no calls: it asks a task queue for work. If a preview
worker asked the queue of dev, Temporal would give it some of dev's reports, and dev some of the preview's.
No header can prevent that.

So `TEMPORAL_TASK_QUEUE` sets the queue of both intake and the worker. The default stays `referrals`.
Workflow IDs also start with the name of the queue, because an ID is unique in the whole Temporal
namespace. Otherwise the preview would answer "already submitted" for a report that dev knows.

## Removing previews

GitHub cannot reach a cluster on a laptop, so closing a pull request does nothing by itself.
`make previews-sync` asks the public GitHub API which pull requests are open and deletes the other
previews. If GitHub does not answer, it deletes nothing. It creates no previews, and it runs when you run it.

On a cluster that GitHub can reach, the webhook of Diverge could do this. It is off here.

## Permissions

| Who | Can |
|---|---|
| Diverge | Write Deployments, Services, routes, Secrets and more in `dev` and `diverge-system` only |
| Diverge | Read Pods, Services, ConfigMaps and workloads in every namespace (`platform/diverge/reader.yaml`). Version 0.39.0 does not start without it |
| Traefik | Read Secrets and routes in every namespace, which its chart always grants. It is set to watch two |

With its default settings, Diverge can write Secrets and Namespaces in the whole cluster. Diverge gets no GitHub
token, and sends nothing out of the cluster.

## Limits

- Diverge is a young project with one main maintainer. The versions and image digests are pinned, and
  previews are the only thing that depends on it.
- A preview copies the Deployment that runs in dev. Changes to the chart or to `deploy/values.yaml` are
  not part of it.
- `make preview` runs the build of the pull request on your computer, so it refuses forks. Read the code
  first, then use `scripts/preview.sh create-from` with a local clone.
- After new commits, run `make preview PR=7` again.
- A branch without the `TEMPORAL_TASK_QUEUE` setting is refused, because its worker would take the work of
  dev. Rebase it on `main`.
- Prometheus ignores the Pods of previews, so they do not change the dashboard and alerts of dev. Read their
  logs instead.
- Diverge also has `PreviewGroup`, one object for all services. It is not used, because its Pods get an
  HTTP health check, which a gRPC service never passes.
