# Environments

`dev` and `preview` deploy the same thing. Only the differences are written down for each one.

## Quick path

```bash
make postgres ENVIRONMENT=preview
make hello ENVIRONMENT=preview
make test-hello ENVIRONMENT=preview
```

See what would be applied, without a cluster:

```bash
helm template hello platform/charts/service --set image.tag=test \
  -f services/hello/deploy/values.yaml -f services/hello/deploy/values-preview.yaml
kubectl kustomize db/pipeline/k8s/overlays/preview
```

## What differs

| What | `dev` | `preview` |
|---|---|---|
| Namespace | `dev` | `preview` |
| Replicas of hello, intake and router | 2 | 1 |
| Temporal namespace | `referrals-dev` | `referrals-preview` |
| Hello greeting | Hello from paved-road | Hello from a preview |

## Helm or Kustomize

| | Kustomize | Helm |
|---|---|---|
| How it works | Patches plain YAML | Fills in templates with values |
| Best for | A few variants of one thing you own | The same thing many times, or software others install |
| Checks the settings | No | Yes, with a schema |
| Versioned releases and rollback | No, rely on Git | Yes |
| Main cost | Patches get hard to follow as variants grow | Templates are harder to read than YAML |
| Install | Built into `kubectl` | Separate tool |

This repository uses both:

- **Helm** for services, through the [shared chart](../platform/service-chart.md), and for software
  such as Temporal.
- **Kustomize** for the database migrations. There is one of them, and the environments differ in a
  single field.

The services started on Kustomize too. With four of them, the same 60 lines of security settings and
probes existed four times, and a fix had to be made four times. That was the moment to move to a
chart.
