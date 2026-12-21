# Publishing images

A merge to `main` builds an image of every changed service. Nothing is released yet: `make promote`
opens a pull request with the new versions, and merging that pull request is the release. With
[Argo CD](gitops.md), the cluster then picks it up.

```
merge a change → CI tests, builds and pushes → branch "image-tags" → make promote → review and merge
```

## Quick path

1. Merge your change and wait for CI on `main`.
2. Run `make promote`. It needs the `gh` command, logged in as you.
3. Review the pull request. It only changes image tags.
4. Merge it.

To go back to an older version, revert the release pull request. The old image is still there.

## What CI does

| Job | Runs on | What it does | Can write |
|---|---|---|---|
| `test`, `contracts`, `migrations` | Every run | All checks, for all services | Nothing |
| `images` | Every run | Finds the services whose image must be built | Nothing |
| `build` | Pull requests | Builds those images, without publishing | Nothing |
| `push`, `join` | `main` | Publishes one image for amd64 and arm64 | Packages |
| `propose` | `main` | Writes the new tags to the branch `image-tags` | Repository content |

Publishing waits until all checks pass.

The registry sometimes fails for a moment, for example with "unknown blob". So each push is tried up to
three times, 5 and 10 seconds apart. Pushing the same tag again gives the same result.

## Where the versions live

Each image is tagged with the commit it was built from:
`ghcr.io/devpbeat/nestjs-grpc-platform/intake:<commit>`. CI never replaces a published tag.

The released version of a service is in `deploy/image.yaml`, next to its other settings. Local commands
such as `make intake` ignore that file and deploy your working copy.

## When a service is built

- **In a pull request:** when its code changed compared to `main`.
- **On `main`:** when its code changed since the version in `deploy/image.yaml`.

The second rule means that nothing gets lost. If a run fails or is cancelled, the next one still sees
the change. It also prevents a loop: after a release is merged, there is nothing left to build.

Changes to `deploy/` do not count, because settings are not part of the image.

## Adding a service

No workflow change is needed. CI finds every folder in `services/` that has:

- a `Dockerfile`
- a `deploy/values.yaml` with `repository: paved-road/<name>`
- optionally `deploy/build-args`, with extra `docker build` arguments, one per line

The package of a new service is public from the start, because the repository is. The cluster pulls
images without a password, so `make promote` checks that this works and names any image it cannot read.

After the first release, [add the service to Argo CD](gitops.md#add-a-service).

## Why CI does not open the pull request itself

That needs a repository setting that lets every workflow create and approve pull requests, or a
personal token stored as a secret. Both give workflows more power than they need. GitHub also does not
run CI on a pull request that a workflow opened. With your own login, CI runs as usual.

## Run it on your laptop

```bash
./scripts/images.sh list           # every service
./scripts/images.sh changed main   # what your branch would build
./scripts/images.sh build intake   # build one image like CI does
./tests/images_test.sh             # test the rules above
```
