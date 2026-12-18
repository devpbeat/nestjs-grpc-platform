# ADR 0002: Use gRPC and Protobuf between internal services

- **Status:** accepted
- **Date:** 2026-12-18

## Decision

Services inside the platform talk to each other with gRPC, and their contracts are Protobuf files in
`proto/`. An API for browsers or outside partners would use REST with JSON.

## Context

Intake is written in TypeScript and the router in Go. More services and languages may follow. We need:

1. One definition of each API that every language can use.
2. A way to stop a breaking change before it is merged.
3. Clear rules for timeouts and retries between services.

## Comparison

| Topic | gRPC and Protobuf | REST and JSON |
|---|---|---|
| Contract | Required: without the file there is no API | Optional. OpenAPI works well, but only if the team keeps it up to date. |
| Types in each language | Generated | Generated from OpenAPI, or written by hand |
| Breaking changes | `buf breaking` in CI | Similar tools exist for OpenAPI |
| Timeouts | Deadlines are part of the protocol and can be passed on | Each team chooses its own header, if any |
| Errors | A fixed set of status codes | HTTP codes, used differently by each team |
| Message format | Binary and compact | Text, readable by people |
| Debugging | Needs `grpcurl` and the contract | `curl` or a browser |
| Browsers | Need a proxy such as gRPC-Web | Work directly |
| Caching | Nothing built in | HTTP caches and CDNs |
| Load balancing | Needs client settings or a gRPC-aware proxy | Works with any balancer |

## Evidence from this repository

- `make test-contracts` shows that changing a field number, a type or a method name is rejected.
- Intake and the router share one contract across two languages, and CI fails if generated code is
  out of date.
- Adding `navigator_team` to the intake response was accepted as a compatible change.
- The costs were real too. Load balancing needed a headless Service and a client setting, and the
  client first took about 20 seconds to find the router again after an outage. Tuning its DNS
  settings reduced that to about 1 second.

Speed was not a reason for this decision. We have not measured it, and at this volume it would not
matter.

## Consequences

**We gain** contracts that are checked automatically, generated types and deadlines that work the
same way everywhere.

**We pay:**

- **Extra tools.** Everyone needs buf, and people debugging need `grpcurl`.
- **Load balancing is our job.** See [the router service](../contracts/router.md#load-balancing).
- **Rules still need code.** Protobuf has no required fields, so each service checks its input.
- **A second style at the edge.** A public API would need a REST layer or a gateway.

## Alternatives

| Option | Why not |
|---|---|
| REST with OpenAPI | Can reach similar safety, but the contract can drift from the code unless we enforce it |
| GraphQL | Made for clients that choose their own fields, which services with fixed needs do not |
| Messages on a queue | Good for events. Intake needs an immediate answer, and Temporal already handles the slow work. |

## When REST is the better choice

- The callers are browsers, or partners who expect plain HTTP.
- Responses should be cached by standard HTTP tools.
- People need to explore the API by hand.
- There is one service in one language, and a contract pipeline would be more work than it saves.
