import { createServer } from 'node:http';
import { NativeConnection, Runtime, Worker } from '@temporalio/worker';
import { Pool } from 'pg';
import { createActivities } from './activities';
import { handleCodecRequest } from './codec-server';
import { config } from './config';
import { EncryptionCodec } from './encryption';
import { createReferralStore } from './referral-store';
import { startTracing } from './tracing';
import { tracingOptions } from './worker-tracing';

/** In seconds. */
const LATENCY_BUCKETS = [0.001, 0.0025, 0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 5, 10, 60];

async function main(): Promise<void> {
  if (!process.env.DATABASE_URL) throw new Error('DATABASE_URL is required');
  // Without the key, refuse to start rather than send report data to Temporal in plain text.
  const codec = EncryptionCodec.fromEnv();
  // The SDK measures workflows and activities itself. This must run before the first connection.
  Runtime.install({
    telemetryOptions: {
      metrics: {
        prometheus: {
          bindAddress: `0.0.0.0:${process.env.METRICS_PORT ?? 9464}`,
          countersTotalSuffix: true,
          unitSuffix: true,
          useSecondsForDurations: true,
          // The default starts at 100 ms, which would hide the difference between 1 and 99 ms.
          histogramBucketOverrides: {
            activity_schedule_to_start_latency: LATENCY_BUCKETS,
            activity_execution_latency: LATENCY_BUCKETS,
          },
        },
      },
    },
  });
  const tracing = startTracing('referral-worker');
  const pool = new Pool({
    connectionString: process.env.DATABASE_URL,
    max: 10,
    connectionTimeoutMillis: 5000,
    query_timeout: 10_000,
  });
  // Without this listener, losing an idle connection would crash the worker.
  pool.on('error', (error) => console.error('idle connection lost:', error.message));
  const connection = await NativeConnection.connect({ address: config.address });
  try {
    const worker = await Worker.create({
      connection,
      namespace: config.namespace,
      taskQueue: config.taskQueue,
      workflowsPath: require.resolve('./workflows'),
      activities: createActivities(createReferralStore(pool)),
      // Codecs run outside the workflow sandbox, on every payload going to or coming from Temporal.
      dataConverter: { payloadCodecs: [codec] },
      // On SIGTERM, stop taking tasks and give running activities this long to finish.
      shutdownGraceTime: '20 seconds',
      ...(tracing && tracingOptions(tracing)),
    });
    // Readiness: healthy only while the worker is polling for tasks. The same port is the codec
    // server, which the Temporal CLI and the Web UI use to read payloads.
    const codecOptions = { allowedOrigin: process.env.CODEC_ALLOWED_ORIGIN };
    const health = createServer(async (request, response) => {
      if (await handleCodecRequest(codec, request, response, codecOptions)) return;
      response.writeHead(worker.getState() === 'RUNNING' ? 200 : 503).end();
    }).listen(8080);
    try {
      await worker.run();
    } finally {
      health.close();
    }
  } finally {
    await connection.close();
    await pool.end();
    await tracing?.stop();
  }
}

main().catch((error) => {
  console.error(error);
  process.exit(1);
});
