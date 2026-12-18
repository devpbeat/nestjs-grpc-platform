import { createServer } from 'node:http';
import { NativeConnection, Worker } from '@temporalio/worker';
import * as activities from './activities';
import { config } from './config';
import { TASK_QUEUE } from './types';

async function main(): Promise<void> {
  const connection = await NativeConnection.connect({ address: config.address });
  try {
    const worker = await Worker.create({
      connection,
      namespace: config.namespace,
      taskQueue: TASK_QUEUE,
      workflowsPath: require.resolve('./workflows'),
      activities,
      // On SIGTERM, stop taking tasks and give running activities this long to finish.
      shutdownGraceTime: '20 seconds',
    });
    // Readiness: healthy only while the worker is polling for tasks.
    const health = createServer((_request, response) => {
      response.writeHead(worker.getState() === 'RUNNING' ? 200 : 503).end();
    }).listen(8080);
    try {
      await worker.run();
    } finally {
      health.close();
    }
  } finally {
    await connection.close();
  }
}

main().catch((error) => {
  console.error(error);
  process.exit(1);
});
