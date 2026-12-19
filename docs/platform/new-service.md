# Create a service

One command creates a NestJS gRPC service with tests, a contract, a database and deployment settings.
It passes CI as it is.

## Quick path

```bash
make new-service name=notifier   # write the files
make test                        # run its tests with all the others
make postgres                    # only once per environment
make deploy name=notifier        # apply its migrations, build it and run it in dev
```

Call it:

```bash
kubectl --context kind-paved-road -n dev port-forward service/notifier 50051 &
grpcurl -plaintext -import-path proto -proto referrals/notifier/v1/notifier.proto \
  -d '{"message": "hello"}' localhost:50051 referrals.notifier.v1.NotifierService/Ping
```

## What you get

| Path | Content |
|---|---|
| `services/notifier/` | The service: one method, health checks, metrics, clean shutdown, tests, Dockerfile |
| `services/notifier/deploy/` | Settings for the [shared chart](service-chart.md) |
| `proto/referrals/notifier/v1/` | The [contract](../contracts/protobuf.md), with a `Ping` method to replace |
| `db/notifier/` | [Migrations](../database/migrations.md) for its own database, with an example table |

## Names

A name has 2 to 25 lowercase letters and digits, and starts with a letter. Kubernetes allows no
underscore, Protobuf no dash and npm no uppercase, so this is what works everywhere.

Names that exist already, or that would clash with Postgres, Protobuf or Node.js, are rejected before
anything is written. If writing fails halfway, the files written so far are removed.

## Make it yours

1. Replace `Ping` in the `.proto` file with your first method, then run `make generate`.
2. Implement it in `src/notifier.controller.ts` and change the test.
3. Replace the example table. Until the first merge you may edit that file. Update the checksums
   [as described here](../database/migrations.md#add-a-change), with `db/notifier` as the folder.

The template has no tracing. To add it, copy what intake does, see [traces](../observability/tracing.md).

Nothing in the new service reads the database yet. To connect, add `pg` and copy the `env` section of
`workflows/deploy/values.yaml`, with `notifier` as the database. No database needed? Delete
`db/notifier`, and `make deploy` skips that step.

## What can be customised

| What | Where |
|---|---|
| Replicas, memory, configuration, secrets, probes | `deploy/values.yaml`, see [the options](service-chart.md#what-you-can-change) |
| Settings for one environment | `deploy/values-dev.yaml` or `deploy/values-preview.yaml` |
| Extra options for the image build | `deploy/build-args`, one argument per line, paths from the top of the repository |
| Contracts to generate code from, for example to call another service | `paths` in `buf.gen.yaml` |
| Dependencies, code, Dockerfile | Anything: the files belong to the service |

The chart's security settings, the readiness probe and the memory limit cannot be turned off.

## Nothing to register

The tools look for folders and files, so there is no list to extend and no workflow to copy.

| Found by | Used for |
|---|---|
| `services/*/` with `package.json` or `go.mod` | Unit tests in `make test` |
| `services/*/deploy/values.yaml` | Chart checks, and `make deploy` by image name |
| `services/*/buf.gen.yaml` | `make generate` |
| `proto/` | `make contracts` |
| `db/*/` | `make migrations` |
| A Pod port named `metrics` | Prometheus |

The one exception is deliberate: whether [Argo CD](gitops.md#add-a-service) runs the service in the
cluster. That is one line, added after the first release.

This also works for a service written by hand, in any language the test step knows.

## When the template changes

Existing services do not change with it. Most improvements reach them in another way:

| Part | How a service gets an update |
|---|---|
| Security settings, probes, rollout | Shared chart: on the next deploy |
| CI checks and deploy scripts | Shared: immediately |
| Code copied from the template, such as `src/metrics.ts` or the Dockerfile | A pull request per service |

So put a rule in the shared parts when you can, and keep the template small. To see how far a file is
from the current template:

```bash
file=src/metrics.ts
sed 's/__name__/notifier/g; s/__Name__/Notifier/g; s/__NAME__/NOTIFIER/g' \
  "templates/service/services/__name__/$file" | diff - "services/notifier/$file"
```

If the same copied file needs updates again and again, move it to a shared package.

## Change the template

The files are in `templates/service/`, in the same folders as in the repository. `__name__`,
`__Name__` and `__NAME__` are replaced, in paths too. There is no other logic.

`make test-scaffold` creates a service in a copy of the repository, runs every check on it and starts
its image. Run it after any change to the template, the chart or the checks.

## Remove a service

```bash
helm --kube-context kind-paved-road -n dev uninstall notifier
kubectl --context kind-paved-road delete -k db/notifier/k8s/overlays/dev
```

Then delete its three folders. The database itself stays in Postgres until somebody drops it.
