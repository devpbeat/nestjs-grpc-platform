import { trace } from '@opentelemetry/api';
import { makeWorkflowExporter, OpenTelemetryActivityInboundInterceptor } from '@temporalio/interceptors-opentelemetry-v2';
import type { ActivityInterceptorsFactory, WorkerOptions } from '@temporalio/worker';
import type { Tracing } from './tracing';

/** Runs inside the workflow sandbox, so the worker bundles it together with the workflow code. */
export const workflowTracingModules = [
  require.resolve('@temporalio/interceptors-opentelemetry-v2/lib/workflow-interceptors'),
];

/** Temporal runs every retry as a new activity execution, so every retry gets its own span. */
const traceActivity: ActivityInterceptorsFactory = (ctx) => ({
  inbound: new OpenTelemetryActivityInboundInterceptor(ctx),
});

const recordAttempt: ActivityInterceptorsFactory = (ctx) => ({
  inbound: {
    execute(input, next) {
      trace.getActiveSpan()?.setAttribute('temporal.attempt', ctx.info.attempt);
      return next(input);
    },
  },
});

export function tracingOptions({
  processor,
  resource,
}: Tracing): Pick<WorkerOptions, 'interceptors' | 'sinks'> {
  return {
    interceptors: {
      workflowModules: workflowTracingModules,
      activity: [traceActivity, recordAttempt],
    },
    // Workflow code cannot use the network. It hands finished spans to the worker through a sink.
    sinks: { exporter: makeWorkflowExporter(processor, resource) },
  };
}
