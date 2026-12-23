import path from 'node:path';
import { TestWorkflowEnvironment } from '@temporalio/testing';
import { Worker } from '@temporalio/worker';
import { ApplicationFailure, WorkflowFailedError, type WorkflowHandle } from '@temporalio/client';
import { afterAll, afterEach, beforeAll, expect, test, vi } from 'vitest';
import { createActivities, type Activities } from '../src/activities';
import type { Referral } from '../src/referral-store';
import { TASK_QUEUE, type Report } from '../src/types';
import { workflowIdFor } from '../src/workflow-id';
import { importReport, progressQuery, reviewSignal } from '../src/workflows';

let env: TestWorkflowEnvironment;

beforeAll(async () => {
  env = await TestWorkflowEnvironment.createTimeSkipping();
}, 120_000);

afterAll(async () => {
  await env?.teardown();
});

afterEach(() => vi.unstubAllEnvs());

const report: Report = {
  reportId: 'R-1',
  patient: { familyName: 'Example', givenName: 'Ada', birthDate: '1970-01-01' },
  primarySite: 'breast',
  text: 'Synthetic report',
};

/** Keeps referrals in memory. The real SQL is tested in commit.test.ts. */
const saved = new Map<string, Referral>();
const notified: string[] = [];
const activities = createActivities({
  async save(referral) {
    saved.set(referral.reportId, referral);
    return `record-${referral.reportId}`;
  },
  async markNotified(recordId) {
    notified.push(recordId);
  },
});

/** Wraps every activity so the test can see the order in which they ran. */
function recordCalls(calls: string[], overrides: Partial<Activities>): Activities {
  const wrapped = Object.entries({ ...activities, ...overrides }).map(([name, activity]) => [
    name,
    (...args: unknown[]) => {
      calls.push(name);
      return (activity as (...input: unknown[]) => unknown)(...args);
    },
  ]);
  return Object.fromEntries(wrapped) as Activities;
}

/** Starts one report with real retries. Waiting time is skipped once the test awaits the result. */
async function run(
  input: Report,
  calls: string[],
  overrides: Partial<Activities> = {},
  interact: (handle: WorkflowHandle<typeof importReport>) => Promise<void> = async () => {},
) {
  const worker = await Worker.create({
    connection: env.nativeConnection,
    taskQueue: TASK_QUEUE,
    workflowsPath: path.join(__dirname, '../src/workflows.ts'),
    activities: recordCalls(calls, overrides),
  });

  return worker.runUntil(async () => {
    const handle = await env.client.workflow.start(importReport, {
      args: [input],
      taskQueue: TASK_QUEUE,
      workflowId: workflowIdFor(input.reportId),
    });
    await interact(handle);
    return handle.result();
  });
}

test('runs every step in order and returns the stored record', async () => {
  const calls: string[] = [];
  const result = await run(report, calls);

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
    status: 'imported',
    reportId: 'R-1',
    patientId: expect.stringMatching(/^patient-/),
    recordId: 'record-R-1',
  });
}, 60_000);

test('records when the report was received and that the navigator was told', async () => {
  let started: Date | undefined;
  await run({ ...report, reportId: 'R-10' }, [], {}, async (handle) => {
    await handle.result();
    started = (await handle.describe()).startTime;
  });

  expect(saved.get('R-10')?.receivedAt).toBe(started?.toISOString());
  expect(notified).toContain('record-R-10');
}, 60_000);

test('retries a failing match without repeating finished steps', async () => {
  vi.stubEnv('MATCH_FAILURES', '3');
  const calls: string[] = [];
  const result = await run({ ...report, reportId: 'R-2' }, calls);

  expect(result).toMatchObject({ recordId: 'record-R-2' });
  expect(calls).toEqual([
    'upload',
    'map',
    'validate',
    'matchPatient',
    'matchPatient',
    'matchPatient',
    'matchPatient',
    'commit',
    'reconcile',
    'notifyNavigator',
  ]);
}, 60_000);

test('commits once when the write succeeds but its response is lost', async () => {
  const calls: string[] = [];
  let attempts = 0;
  const result = await run({ ...report, reportId: 'R-4' }, calls, {
    async commit(mapped, patientId) {
      const recordId = await activities.commit(mapped, patientId);
      attempts += 1;
      if (attempts === 1) throw new Error('connection lost after the write');
      return recordId;
    },
  });

  expect(attempts).toBe(2);
  expect(result).toMatchObject({ recordId: 'record-R-4' });
  expect([...saved.keys()].filter((id) => id === 'R-4')).toHaveLength(1);
  expect(calls.filter((name) => name === 'matchPatient')).toHaveLength(1);
}, 60_000);

test('does not retry a validation error', async () => {
  const calls: string[] = [];
  const error = await run({ ...report, reportId: 'R-3', primarySite: ' ' }, calls).catch((e) => e);

  expect(error).toBeInstanceOf(WorkflowFailedError);
  expect(error.cause.cause).toBeInstanceOf(ApplicationFailure);
  expect(error.cause.cause).toMatchObject({ type: 'ValidationError', nonRetryable: true });
  expect(calls).toEqual(['upload', 'map', 'validate']);
}, 60_000);

/** Without a birth date the match is uncertain. */
const uncertain = (reportId: string): Report => ({
  ...report,
  reportId,
  patient: { ...report.patient, birthDate: '' },
});

async function waitForReview(handle: WorkflowHandle<typeof importReport>): Promise<void> {
  await vi.waitFor(
    async () =>
      expect(await handle.query(progressQuery)).toEqual({ step: 'review', review: 'waiting' }),
    { timeout: 10_000 },
  );
}

test('imports an uncertain match after a person approves it', async () => {
  const calls: string[] = [];
  let finished: unknown;
  const result = await run(uncertain('R-5'), calls, {}, async (handle) => {
    await waitForReview(handle);
    expect(calls).not.toContain('commit');
    await handle.signal(reviewSignal, { decision: 'approve', reviewer: 'reviewer-1' });
    await handle.result();
    finished = await handle.query(progressQuery);
  });

  expect(result).toMatchObject({ status: 'imported', recordId: 'record-R-5' });
  expect(finished).toEqual({ step: 'done', review: 'approved' });
}, 60_000);

test('asks the navigator team for a review only when the match is uncertain', async () => {
  const teams: string[] = [];
  const requestReview = async (_reportId: string, team: string) => {
    teams.push(team);
  };
  await run({ ...report, reportId: 'R-12' }, [], { requestReview });
  expect(teams).toEqual([]);

  await run({ ...uncertain('R-13'), navigatorTeam: 'breast' }, [], { requestReview }, async (handle) => {
    await waitForReview(handle);
    expect(teams).toEqual(['breast']);
    await handle.signal(reviewSignal, { decision: 'approve', reviewer: 'reviewer-1' });
  });
  expect(teams).toEqual(['breast']);
}, 60_000);

test('marks new workflows with the review patch, so the next version can tell them apart', async () => {
  await run(uncertain('R-14'), [], {}, async (handle) => {
    await waitForReview(handle);
    const { events } = await handle.fetchHistory();
    const markers = (events ?? []).filter((event) => event.markerRecordedEventAttributes);
    expect(markers.map((event) => event.markerRecordedEventAttributes?.markerName)).toEqual([
      'core_patch',
    ]);
    await handle.signal(reviewSignal, { decision: 'approve', reviewer: 'reviewer-1' });
  });
}, 60_000);

test('stores nothing when a person rejects the match', async () => {
  const calls: string[] = [];
  const result = await run(uncertain('R-6'), calls, {}, async (handle) => {
    await waitForReview(handle);
    await handle.signal(reviewSignal, { decision: 'reject', reviewer: 'reviewer-1' });
  });

  expect(result).toEqual({ status: 'rejected', reportId: 'R-6' });
  expect(calls).toEqual(['upload', 'map', 'validate', 'matchPatient', 'requestReview']);
}, 60_000);

test('fails when nobody reviews the match within 3 days', async () => {
  const calls: string[] = [];
  const error = await run(uncertain('R-7'), calls, {}, waitForReview).catch((e) => e);

  expect(error).toBeInstanceOf(WorkflowFailedError);
  expect(error.cause).toMatchObject({ type: 'ReviewTimeout' });
  expect(calls).not.toContain('commit');
}, 60_000);

test('ignores an unknown decision and one sent before the review starts', async () => {
  const calls: string[] = [];
  const result = await run(uncertain('R-8'), calls, {}, async (handle) => {
    await handle.signal(reviewSignal, { decision: 'approve', reviewer: 'too-early' });
    await waitForReview(handle);
    await handle.signal(reviewSignal, { decision: 'maybe', reviewer: 'reviewer-1' } as never);
    await waitForReview(handle);
    await handle.signal(reviewSignal, { decision: 'reject', reviewer: 'reviewer-1' });
  });

  expect(result).toMatchObject({ status: 'rejected' });
}, 60_000);

test('the review threshold can be changed', async () => {
  vi.stubEnv('MATCH_REVIEW_THRESHOLD', '0.1');
  const result = await run(uncertain('R-9'), []);
  expect(result).toMatchObject({ status: 'imported' });
}, 60_000);

test('derives the workflow ID from the report ID', () => {
  expect(workflowIdFor('R-1')).toBe('referral-R-1');
  expect(() => workflowIdFor(' ')).toThrow('reportId is required');
});
