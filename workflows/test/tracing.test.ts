import path from 'node:path';
import { InMemorySpanExporter } from '@opentelemetry/sdk-trace-node';
import type { History } from '@temporalio/common/lib/proto-utils';
import { TestWorkflowEnvironment } from '@temporalio/testing';
import { Worker } from '@temporalio/worker';
import { afterAll, beforeAll, expect, test, vi } from 'vitest';
import { createActivities } from '../src/activities';
import { startTracing } from '../src/tracing';
import { TASK_QUEUE } from '../src/types';
import { tracingOptions, workflowTracingModules } from '../src/worker-tracing';
import { importReport, progressQuery, reviewSignal } from '../src/workflows';

const workflowsPath = path.join(__dirname, '../src/workflows.ts');
const exporter = new InMemorySpanExporter();
const tracing = startTracing('test', exporter)!;
let env: TestWorkflowEnvironment;

beforeAll(async () => {
  env = await TestWorkflowEnvironment.createTimeSkipping();
}, 120_000);

afterAll(async () => {
  await env?.teardown();
});

/** Runs a report that needs a retry and a review, the longest way through the workflow. */
async function record(workflowId: string, traced: boolean): Promise<History> {
  const worker = await Worker.create({
    connection: env.nativeConnection,
    taskQueue: TASK_QUEUE,
    workflowsPath,
    activities: createActivities({ save: async () => 'record-1', markNotified: async () => {} }),
    ...(traced && tracingOptions(tracing)),
  });
  return worker.runUntil(async () => {
    const handle = await env.client.workflow.start(importReport, {
      args: [
        {
          reportId: workflowId,
          patient: { familyName: 'Example', givenName: 'Ada', birthDate: '' },
          primarySite: 'breast',
          text: 'Synthetic report',
        },
      ],
      taskQueue: TASK_QUEUE,
      workflowId,
    });
    await vi.waitFor(
      async () => expect(await handle.query(progressQuery)).toMatchObject({ review: 'waiting' }),
      { timeout: 10_000 },
    );
    await handle.signal(reviewSignal, { decision: 'approve', reviewer: 'reviewer-1' });
    await handle.result();
    return handle.fetchHistory();
  });
}

// A deploy can turn tracing on or off while workflows are running.
test.each([
  ['on', false],
  ['off', true],
])('a running workflow survives turning tracing %s', async (_change, before) => {
  vi.stubEnv('MATCH_FAILURES', '1');
  const history = await record(`R-${before}`, before);
  await tracing.processor.forceFlush();
  // Guards the test itself: one history has spans behind it, the other has none.
  const traced = exporter.getFinishedSpans().some(({ name }) => name === 'RunWorkflow:importReport');
  expect(traced).toBe(before);

  const workflowModules = before ? [] : workflowTracingModules;
  await Worker.runReplayHistory({ workflowsPath, interceptors: { workflowModules } }, history);
}, 60_000);
