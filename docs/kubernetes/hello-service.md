# Hello service: the four basic objects

The hello service shows how a container gets deployed, configured and reached inside the cluster.

## Quick path

```bash
make up
make postgres      # see postgres.md
make hello         # build, load and deploy to the dev namespace
make test-hello    # call it through a port-forward
```

To call it yourself:

```bash
kubectl --context kind-paved-road -n dev port-forward service/hello 8080:80
curl http://localhost:8080
```

## The objects

| Object | What it does here | File |
|---|---|---|
| Deployment | Keeps two Pods running and replaces them during an update | `deployment.yaml` |
| Service | Gives those Pods one stable name and address | `service.yaml` |
| ConfigMap | Holds the greeting | `configmap.yaml` |
| Secret | Holds the API token | Created by `make hello`, never committed |

The files are templates in `platform/charts/service/templates/`, shared by every service. The hello
service only sets its own values in `services/hello/deploy/`. To see the final objects:

```bash
helm template hello platform/charts/service -f services/hello/deploy/values.yaml --set image.tag=test
```

See [environments](environments.md) for how `dev` and `preview` differ.

## How labels connect them

Objects find Pods by label, not by name. Three places must agree on `app.kubernetes.io/name: hello`:

1. The Pod template in the Deployment sets the label.
2. The Deployment selector uses it to know which Pods it owns.
3. The Service selector uses it to know where to send traffic.

If the Service selector is wrong, nothing fails at deploy time. The Service simply has no endpoints.
Check with:

```bash
kubectl --context kind-paved-road -n dev get endpointslices -l kubernetes.io/service-name=hello
```

## What happens when you apply the Deployment

1. The API server validates the object and stores it.
2. The Deployment controller creates a ReplicaSet for this version of the Pod template.
3. The ReplicaSet controller creates two Pods.
4. The scheduler assigns each Pod to a node.
5. The kubelet on that node starts the container.
6. Once a Pod is ready, its address is added to the Service endpoints.

See [health and resources](health-and-resources.md) for what happens when a Pod is unhealthy.

## Things to know

- **A Secret is encoded, not encrypted.** Base64 hides nothing. Access is controlled by RBAC, and
  encryption at rest has to be enabled on the cluster.
- **Environment variables are read once.** Editing a ConfigMap does not change running Pods. The chart
  puts a checksum of the config on the Pods, so a change replaces them.
- **The token stays in the cluster.** `make hello` generates it the first time. `make down` deletes it.
