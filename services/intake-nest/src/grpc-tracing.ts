import { Metadata, status, type ServerUnaryCall } from '@grpc/grpc-js';
import type { CallHandler, ExecutionContext, NestInterceptor } from '@nestjs/common';
import { context, propagation, SpanKind, SpanStatusCode, trace, type Span } from '@opentelemetry/api';
import { finalize, Observable, tap } from 'rxjs';
import { codeOf } from './metrics.js';

const tracer = trace.getTracer('intake');

/** A rejected report is the sender's mistake. Only these codes mean that this service failed. */
const SERVER_ERRORS = new Set(['UNKNOWN', 'DEADLINE_EXCEEDED', 'INTERNAL', 'UNAVAILABLE']);

function setCode(span: Span, code: string, failed: boolean): void {
  span.setAttribute('rpc.response.status_code', code);
  if (failed) span.setStatus({ code: SpanStatusCode.ERROR });
}

/** Gives every incoming gRPC call a span. It continues the trace of the caller, if there is one. */
export class TracingInterceptor implements NestInterceptor {
  intercept(execution: ExecutionContext, next: CallHandler): Observable<unknown> {
    const [, metadata, call] = execution.getArgs<[unknown, Metadata, ServerUnaryCall<unknown, unknown>]>();
    const parent = propagation.extract(context.active(), metadata, {
      get: (carrier, key) => carrier.get(key).map(String),
      keys: (carrier) => Object.keys(carrier.getMap()),
    });
    return new Observable((subscriber) => {
      const span = tracer.startSpan(call.getPath().slice(1), { kind: SpanKind.SERVER }, parent);
      // Subscribing runs the handler, so everything the handler starts becomes a child of this span.
      return context.with(trace.setSpan(parent, span), () =>
        next
          .handle()
          .pipe(
            tap({
              next: () => setCode(span, 'OK', false),
              error: (error) => setCode(span, codeOf(error), SERVER_ERRORS.has(codeOf(error))),
            }),
            // Also runs when the caller hangs up.
            finalize(() => span.end()),
          )
          .subscribe(subscriber),
      );
    });
  }
}

/** Runs an outgoing gRPC call in a span. The metadata carries the trace to the other service. */
export function traceCall<T>(method: string, call: (metadata: Metadata) => Promise<T>): Promise<T> {
  return tracer.startActiveSpan(method, { kind: SpanKind.CLIENT }, async (span) => {
    const metadata = new Metadata();
    propagation.inject(context.active(), metadata, {
      set: (carrier, key, value) => carrier.set(key, value),
    });
    try {
      const reply = await call(metadata);
      setCode(span, 'OK', false);
      return reply;
    } catch (error) {
      setCode(span, status[(error as { code?: number }).code ?? status.UNKNOWN] ?? 'UNKNOWN', true);
      throw error;
    } finally {
      span.end();
    }
  });
}
