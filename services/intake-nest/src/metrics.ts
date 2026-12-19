import { createServer, type Server } from 'node:http';
import { status } from '@grpc/grpc-js';
import { type CallHandler, type ExecutionContext, type NestInterceptor } from '@nestjs/common';
import { RpcException } from '@nestjs/microservices';
import { collectDefaultMetrics, Histogram, Registry } from 'prom-client';
import { tap, type Observable } from 'rxjs';

export const registry = new Registry();
collectDefaultMetrics({ register: registry });

// The labels have few possible values. A report ID here would create one time series per report.
const duration = new Histogram({
  name: 'grpc_server_handling_seconds',
  help: 'Time to answer a gRPC call, by method and status code',
  labelNames: ['grpc_method', 'grpc_code'],
  buckets: [0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5, 10],
  registers: [registry],
});

/** Name of the gRPC status that the caller receives. */
export function codeOf(error: unknown): string {
  const detail = error instanceof RpcException ? error.getError() : undefined;
  const code = typeof detail === 'object' ? (detail as { code?: number }).code : undefined;
  return status[code ?? status.UNKNOWN] ?? 'UNKNOWN';
}

/** Records every gRPC call. One histogram gives the rate, the errors and the duration. */
export class MetricsInterceptor implements NestInterceptor {
  intercept(context: ExecutionContext, next: CallHandler): Observable<unknown> {
    const stop = duration.startTimer({ grpc_method: context.getHandler().name });
    return next.handle().pipe(
      tap({
        // Not `complete`: NestJS stops listening after the one reply of a unary call.
        next: () => stop({ grpc_code: 'OK' }),
        error: (error) => stop({ grpc_code: codeOf(error) }),
      }),
    );
  }
}

/** Serves the metrics over HTTP, on a port that is not part of the Service. */
export function serveMetrics(port: number): Server {
  return createServer(async (request, response) => {
    if (request.url !== '/metrics') return void response.writeHead(404).end();
    const body = await registry.metrics();
    response.writeHead(200, { 'content-type': registry.contentType }).end(body);
  }).listen(port);
}
