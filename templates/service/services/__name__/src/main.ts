import { create__Name__App } from './app.js';
import { serveMetrics } from './metrics.js';

const url = process.env.GRPC_URL ?? '0.0.0.0:50051';
const app = await create__Name__App(url);
// On SIGTERM, finish open requests before closing.
app.enableShutdownHooks();
await app.listen();
// It must not keep the process alive once the gRPC server has stopped.
serveMetrics(Number(process.env.METRICS_PORT ?? 9464)).unref();
console.log(`__name__ listening on ${url}`);
