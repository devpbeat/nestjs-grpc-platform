import path from 'node:path';
import { TestWorkflowEnvironment } from '@temporalio/testing';
import { Worker } from '@temporalio/worker';
import { afterAll, beforeAll, expect, test } from 'vitest';
import * as stubs from '../src/activities';
import { TASK_QUEUE, type Report } from '../src/types';
import { workflowIdFor } from '../src/workflow-id';
import { importReport } from '../src/workflows';

let env: TestWorkflowEnvironment;

beforeAll(async () => {
  env = await TestWorkflowEnvironment.createTimeSkipping();
}, 120_000);

afterAll(async () => {
  await env?.teardown();
});

const report: Report = {
  reportId: 'R-1',
  patient: { familyName: 'Example', givenName: 'Ada', birthDate: '1970-01-01' },
  primarySite: 'breast',
  text: 'Synthetic report',
};

/** Wraps every activity so the test can see the order in which they ran. */
function recordCalls(calls: string[]): typeof stubs {
  const wrapped = Object.entries(stubs).map(([name, activity]) => [
    name,
    (...args: unknown[]) => {
      calls.push(name);
      return (activity as (...input: unknown[]) => unknown)(...args);
    },
  ]);
  return Object.fromEntries(wrapped);
}

test('runs every step in order and returns the stored record', async () => {
  const calls: string[] = [];
  const worker = await Worker.create({
    connection: env.nativeConnection,
    taskQueue: TASK_QUEUE,
    workflowsPath: path.join(__dirname, '../src/workflows.ts'),
    activities: recordCalls(calls),
  });

  const result = await worker.runUntil(
    env.client.workflow.execute(importReport, {
      args: [report],
      taskQueue: TASK_QUEUE,
      workflowId: workflowIdFor(report.reportId),
    }),
  );

  expect(calls).toEqual([
    'upload',
    'map',
    'validate',
    'matchPatient',
    'commit',
    'reconcile',
    'notifyNavigator',
  ]);
  expect(result).toEqual({
    reportId: 'R-1',
    patientId: expect.stringMatching(/^patient-/),
    recordId: 'record-R-1',
  });
}, 60_000);

test('derives the workflow ID from the report ID', () => {
  expect(workflowIdFor('R-1')).toBe('referral-R-1');
  expect(() => workflowIdFor(' ')).toThrow('reportId is required');
});
