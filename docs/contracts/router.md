# Router service

The router decides which navigator team follows up a referral. It is written in Go and called by the
NestJS intake service. Both generate their code from the same contract, `proto/referrals/router/v1/`.

## Quick path

```bash
make router
make intake
make test-intake    # checks that the team comes from the Go service
```

## Rules

| Body site | Team |
|---|---|
| `breast` | `breast-care` |
| `cervix` | `gynaecology` |
| `colon`, `rectum` | `digestive` |
| `lung` | `thoracic` |
| Anything else | `general` |

The request holds only the body site. The router does not need patient details, so it does not get them.

## When the router is down

Routing is helpful but not essential, so a failure must not lose a referral. Intake uses the
`general` team and continues. Measured on the local cluster, the right team was chosen again about 1
second after the router came back.

## Deadlines

The caller of intake sets a deadline for the whole request. Intake passes on what is left of it, with
a maximum of 1 second for routing. Without this, the router could keep working on a request whose
caller has already given up.

## Load balancing

A normal Kubernetes Service picks a Pod for each **connection**. gRPC keeps one connection open and
sends every call over it, so one Pod would get all the work.

Two settings fix this:

1. The Service is headless (`clusterIP: None`), so DNS returns the address of every Pod.
2. The client uses `round_robin`, which connects to all of them and takes turns.

The alternative is a service mesh or a proxy that understands gRPC. It needs no client settings, but
it is one more system to operate.
