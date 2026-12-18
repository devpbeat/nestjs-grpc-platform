# Environments with Kustomize

`dev` and `preview` deploy the same base. Each overlay holds only what is different.

## Quick path

```bash
make postgres ENVIRONMENT=preview
make hello ENVIRONMENT=preview
make test-hello ENVIRONMENT=preview
```

See exactly what would be applied, without a cluster:

```bash
kubectl kustomize services/hello/k8s/overlays/preview
```

## What differs

| Setting | Base | `dev` | `preview` |
|---|---|---|---|
| Namespace | None | `dev` | `preview` |
| Replicas | 2 | Same as base | 1 |
| Greeting | Hello from paved-road | Same as base | Hello from a preview |

## Why the ConfigMap name has a hash

Kustomize names it `hello-<hash of the content>` and updates the Deployment to match. A config change
therefore changes the Pod template, so Kubernetes rolls out new Pods. Old ConfigMaps stay in the
cluster, which lets a rollback find the config it needs. They have to be cleaned up separately.

## Helm or Kustomize

| | Kustomize | Helm |
|---|---|---|
| How it works | Patches plain YAML | Fills in templates with values |
| Best for | A few variants of something you own | Packaging something others install with their own settings |
| Versioned releases and rollback | No, rely on Git | Yes |
| Main cost | Patches get hard to follow as variants grow | Templates are harder to read and check than YAML |
| Install | Built into `kubectl` | Separate tool |

**In this repository:** Kustomize handles the hello service, where two environments differ by three
settings. Helm installs third-party software such as Temporal. Issue 23 will add a shared chart for
our services, because at that point many teams need the same template with different values.
