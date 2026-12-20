// The worker and intake are separate packages, so each has a copy of this file.
// tests/repo_test.sh checks that both copies are the same.
import { setTimeout as delay } from 'node:timers/promises';
import type { Context } from '@opentelemetry/api';
import { OTLPTraceExporter } from '@opentelemetry/exporter-trace-otlp-proto';
import { resourceFromAttributes, type Resource } from '@opentelemetry/resources';
import {
  BatchSpanProcessor,
  NodeTracerProvider,
  type ReadableSpan,
  type Span,
  type SpanExporter,
  type SpanProcessor,
} from '@opentelemetry/sdk-trace-node';

/** Longest time for one export, and for sending the last spans on shutdown. */
const EXPORT_TIMEOUT_MS = 2_000;

/** Everything else is removed, so a new attribute stays private until someone adds it here. */
const SAFE_ATTRIBUTES = new Set([
  'exception.type',
  'rpc.response.status_code',
  'run_id',
  'temporal.attempt',
  'temporalActivityId',
  'temporalWorkflowId',
]);

type Attributes = ReadableSpan['attributes'];

function safe(attributes: Attributes = {}): Attributes {
  return Object.fromEntries(Object.entries(attributes).filter(([key]) => SAFE_ATTRIBUTES.has(key)));
}

/**
 * Removes whatever could repeat report data before a span leaves the process. The Temporal
 * interceptors copy error messages into spans, and a database error can quote the row it refused.
 */
class SafeSpanProcessor implements SpanProcessor {
  constructor(private readonly next: SpanProcessor) {}

  onStart(span: Span, parent: Context): void {
    this.next.onStart(span, parent);
  }

  onEnd(span: ReadableSpan): void {
    const copy: ReadableSpan = Object.create(span, {
      attributes: { value: safe(span.attributes) },
      events: {
        value: span.events.map((event) => ({ ...event, attributes: safe(event.attributes) })),
      },
      status: { value: { code: span.status.code } },
    });
    this.next.onEnd(copy);
  }

  forceFlush(): Promise<void> {
    return this.next.forceFlush();
  }

  shutdown(): Promise<void> {
    return this.next.shutdown();
  }
}

export interface Tracing {
  processor: SpanProcessor;
  resource: Resource;
  /** Sends the last spans. Gives up after two seconds, so it never holds up a shutdown. */
  stop(): Promise<void>;
}

/** Without OTEL_EXPORTER_OTLP_ENDPOINT there is nowhere to send spans, so tracing stays off. */
function exporterFromEnvironment(): SpanExporter | undefined {
  if (!process.env.OTEL_EXPORTER_OTLP_ENDPOINT) return undefined;
  return new OTLPTraceExporter({ timeoutMillis: EXPORT_TIMEOUT_MS });
}

/** The SDK reads the sampler from OTEL_TRACES_SAMPLER. Its default is parentbased_always_on. */
export function startTracing(
  serviceName: string,
  exporter: SpanExporter | undefined = exporterFromEnvironment(),
): Tracing | undefined {
  if (!exporter) return undefined;
  const resource = resourceFromAttributes({ 'service.name': serviceName });
  // Spans wait in memory and leave in the background. When the queue is full, new ones are dropped.
  const processor = new SafeSpanProcessor(new BatchSpanProcessor(exporter));
  const provider = new NodeTracerProvider({ resource, spanProcessors: [processor] });
  provider.register();
  return {
    processor,
    resource,
    stop: () =>
      Promise.race([
        provider.shutdown().catch(() => {}),
        delay(EXPORT_TIMEOUT_MS, undefined, { ref: false }),
      ]),
  };
}
