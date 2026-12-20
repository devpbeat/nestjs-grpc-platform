# Traces

A trace shows what happened to one report: every step, in order, with its duration. It starts at intake
and ends when the navigator is notified.

![A trace of one report, with a failed match and its retry](trace.png)

## Quick path

```bash
make monitoring                  # also installs Jaeger, which stores the traces
make worker router intake
make demo                        # sends reports, every match fails once
```

Open <http://localhost:3300/d/traces> and select a trace ID. `make test-tracing` checks one report.

## How to read a trace

| Span | Service | Meaning |
|---|---|---|
| `...IntakeService/SubmitReport` | intake | The whole gRPC call |
| `...RouterService/RouteReferral` | intake, then router | The call to the Go router, seen from both sides |
| `StartWorkflow:importReport` | intake | Asking Temporal to start the import |
| `RunWorkflow:importReport` | worker | The whole import, waiting time included |
| `StartActivity:<step>` | worker | One step, from the request until it has a result, retries included |
| `RunActivity:<step>` | worker | One attempt of that step |

A step with three attempts has three `RunActivity` spans below one `StartActivity`. Failed attempts are
marked as errors, and `temporal.attempt` holds the number. The gap between them is the retry delay.

## How one trace crosses every boundary

Every service adds its spans to the trace ID it receives. Only the carrier changes:

| From | To | The trace ID travels in |
|---|---|---|
| intake | router | gRPC metadata (`traceparent`) |
| intake | workflow | A header of the workflow start, which Temporal stores in the history |
| workflow | activity | A header of the activity, also in the history |

The history survives crashes and restarts, so the trace does too. A report that waits three days for a
review continues the same trace afterwards.

A report sent with `make referral` skips intake. Its trace starts at the workflow.

## What a span may contain

Only the attributes listed in `src/tracing.ts`: IDs, the attempt, the gRPC status and the error type.
Everything else is removed before a span leaves intake or the worker, **error messages included**: a
database error can quote the row it refused. Read the message in the Temporal Web UI instead.

- The report ID is part of the workflow ID, so it is visible. It must never contain patient data.
- The router records the method, the peer and the status. It never records the request.
- Tests run a report with known values and search every span for them.

## Sampling

The service that starts a trace decides whether to keep it, and the others follow. This is
*parent-based* sampling. Without it, each service would decide alone and traces would have holes.

Intake keeps every trace, which suits a demo. To keep one in ten, set this in
`services/intake-nest/deploy/values.yaml` and run `make intake`:

```yaml
OTEL_TRACES_SAMPLER: parentbased_traceidratio
OTEL_TRACES_SAMPLER_ARG: "0.1"
```

The decision is made before anyone knows how the report ends, so nine of ten failures are lost too.

## When tracing is off or broken

| Situation | What happens |
|---|---|
| `OTEL_EXPORTER_OTLP_ENDPOINT` is not set | No spans. Everything else works the same |
| Jaeger is down or hangs | Spans are sent in the background, so calls are not slower. Spans that cannot be sent are dropped |
| A Pod stops | It sends its last spans first, for two seconds at most |
| Tracing is turned on or off during an import | The import continues. Replay tests cover both directions |

## Jaeger

- It keeps the latest 2,000 traces in memory. A restart deletes them all.
- Grafana can only reach its read port. Spans arrive on another port, which visitors cannot reach.
- The version stays at 2.20 for now. 2.21 removed the API that Grafana 13.4 uses to search.
- Both Temporal interceptor packages are marked experimental. This project uses the `-v2` package.
  Do not swap it for the older one: the two write incompatible histories.
