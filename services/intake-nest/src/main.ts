import { Client, Connection } from '@temporalio/client';
import { OpenTelemetryWorkflowClientInterceptor } from '@temporalio/interceptors-opentelemetry-v2';
import { createIntakeApp } from './app.js';
import { EncryptionCodec } from './encryption.js';
import { serveMetrics } from './metrics.js';
import { startTracing } from './tracing.js';

const url = process.env.INTAKE_URL ?? '0.0.0.0:50051';
const tracing = startTracing('intake');
// Lazy: the service can start before Temporal does, and answers UNAVAILABLE until it is reachable.
const connection = Connection.lazy({ address: process.env.TEMPORAL_ADDRESS ?? 'localhost:7233' });
const temporal = new Client({
  connection,
  namespace: process.env.TEMPORAL_NAMESPACE ?? 'default',
  // The report becomes the workflow's input. Without the key, refuse to start rather than send it in
  // plain text.
  dataConverter: { payloadCodecs: [EncryptionCodec.fromEnv()] },
  interceptors: { workflow: tracing ? [new OpenTelemetryWorkflowClientInterceptor()] : [] },
});

const app = await createIntakeApp({
  url,
  temporal,
  routerUrl: process.env.ROUTER_URL ?? 'localhost:50052',
  tracing,
});
// On SIGTERM, finish open requests before closing.
app.enableShutdownHooks();
await app.listen();
// It must not keep the process alive once the gRPC server has stopped.
serveMetrics(Number(process.env.METRICS_PORT ?? 9464)).unref();
console.log(`intake listening on ${url}`);
