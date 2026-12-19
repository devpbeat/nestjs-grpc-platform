import { Server, ServerCredentials, status, type handleUnaryCall } from '@grpc/grpc-js';
import type { INestMicroservice } from '@nestjs/common';
import { Client, Connection } from '@temporalio/client';
import { defaultPayloadConverter } from '@temporalio/common';
import { TestWorkflowEnvironment } from '@temporalio/testing';
import { afterAll, beforeAll, expect, test, vi } from 'vitest';
import { createIntakeApp } from '../src/app.js';
import { registry } from '../src/metrics.js';
import { ROUTER_PROTO_FILE } from '../src/router.client.js';
import { connect, freePort, load, report, startRouter, submit } from './support.js';

let env: TestWorkflowEnvironment;
let app: INestMicroservice;
let client: any;
let router: Awaited<ReturnType<typeof startRouter>>;

beforeAll(async () => {
  env = await TestWorkflowEnvironment.createTimeSkipping();
  const routerUrl = `127.0.0.1:${await freePort()}`;
  router = await startRouter(routerUrl);
  const url = `127.0.0.1:${await freePort()}`;
  app = await createIntakeApp({ url, temporal: env.client, routerUrl });
  await app.listen();
  client = connect(url);
}, 120_000);

afterAll(async () => {
  client?.close();
  await app?.close();
  await env?.teardown();
  router?.stop();
});

test('starts the import workflow with the report and the team from the Go router', async () => {
  const reply = await submit(client, { report: report('R-1') });
  expect(reply).toMatchObject({ workflowId: 'referral-R-1', navigatorTeam: 'breast-care' });

  const handle = env.client.workflow.getHandle('referral-R-1');
  expect(await handle.describe()).toMatchObject({ type: 'importReport', taskQueue: 'referrals' });
  const { events } = await handle.fetchHistory();
  const input = events?.[0]?.workflowExecutionStartedEventAttributes?.input?.payloads?.[0];
  expect(defaultPayloadConverter.fromPayload(input!)).toEqual({
    ...report('R-1'),
    navigatorTeam: 'breast-care',
  });
});

test('a preview uses its own task queue and workflow IDs', async () => {
  await submit(client, { report: report('R-9') });
  vi.stubEnv('TEMPORAL_TASK_QUEUE', 'referrals-pr-1');
  try {
    // The same report was already imported by the baseline. The preview still has to import it.
    const reply = await submit(client, { report: report('R-9') });
    expect(reply).toMatchObject({ workflowId: 'referrals-pr-1-R-9' });
    expect(reply.alreadySubmitted ?? false).toBe(false);
    const handle = env.client.workflow.getHandle('referrals-pr-1-R-9');
    expect(await handle.describe()).toMatchObject({ taskQueue: 'referrals-pr-1' });
  } finally {
    vi.unstubAllEnvs();
  }
});

test('does not start a second workflow for the same report', async () => {
  const first = await submit(client, { report: report('R-2') });
  const runId = (await env.client.workflow.getHandle('referral-R-2').describe()).runId;
  const second = await submit(client, { report: report('R-2') });

  expect(first.alreadySubmitted ?? false).toBe(false);
  expect(second).toMatchObject({ workflowId: 'referral-R-2', alreadySubmitted: true });
  expect((await env.client.workflow.getHandle('referral-R-2').describe()).runId).toBe(runId);
});

test.each([
  ['a missing report', {}, 'report is required'],
  ['a missing report ID', { report: { ...report(''), reportId: '' } }, 'report_id'],
  ['an unsafe report ID', { report: report('../R 1') }, 'report_id'],
  ['a missing patient', { report: { ...report('R-3'), patient: undefined } }, 'patient is required'],
  ['a blank primary site', { report: { ...report('R-3'), primarySite: ' ' } }, 'primary_site'],
  [
    'an impossible birth date',
    { report: { ...report('R-3'), patient: { familyName: 'E', givenName: 'A', birthDate: '1970-02-31' } } },
    'birth_date',
  ],
  ['a text that is too long', { report: { ...report('R-3'), text: 'x'.repeat(1_000_001) } }, 'text'],
])('rejects %s', async (_name, request, message) => {
  const error = await submit(client, request).catch((e) => e);
  expect(error.code).toBe(status.INVALID_ARGUMENT);
  expect(error.details).toContain(message);
});

test('counts calls by method and status code', async () => {
  const count = async (code: string): Promise<number> => {
    const metric = await registry.getSingleMetric('grpc_server_handling_seconds')!.get();
    const values = metric.values as { metricName?: string; labels: object; value: number }[];
    const match = values.find(
      ({ metricName, labels }) =>
        metricName === 'grpc_server_handling_seconds_count' &&
        JSON.stringify(Object.entries(labels).sort()) ===
          JSON.stringify([['grpc_code', code], ['grpc_method', 'submitReport']]),
    );
    return match?.value ?? 0;
  };
  const before = { ok: await count('OK'), invalid: await count('INVALID_ARGUMENT') };
  await submit(client, { report: report('R-8') });
  await submit(client, {}).catch(() => {});
  expect(await count('OK')).toBe(before.ok + 1);
  expect(await count('INVALID_ARGUMENT')).toBe(before.invalid + 1);
});

test('accepts a report without a birth date', async () => {
  const input = report('R-4');
  input.patient!.birthDate = '';
  expect(await submit(client, { report: input })).toMatchObject({ workflowId: 'referral-R-4' });
});

test('returns UNAVAILABLE within seconds when Temporal cannot be reached', async () => {
  const url = `127.0.0.1:${await freePort()}`;
  // Nothing listens on port 1.
  const connection = Connection.lazy({ address: '127.0.0.1:1' });
  const other = await createIntakeApp({
    url,
    temporal: new Client({ connection }),
    routerUrl: '127.0.0.1:1',
  });
  await other.listen();
  const target = connect(url);
  try {
    const started = Date.now();
    const error = await submit(target, { report: report('R-5') }).catch((e) => e);
    expect(error.code).toBe(status.UNAVAILABLE);
    expect(error.details).toBe('The import could not be started. Try again.');
    expect(Date.now() - started).toBeLessThan(8_000);
  } finally {
    target.close();
    await other.close();
    await connection.close();
  }
}, 30_000);

/** Starts intake with a router that behaves as the test decides. */
async function withRouter(
  routeReferral: handleUnaryCall<any, any>,
  run: (target: any) => Promise<void>,
): Promise<void> {
  const server = new Server();
  server.addService(load(ROUTER_PROTO_FILE).router.v1.RouterService.service, { routeReferral });
  const port = await new Promise<number>((resolve, reject) =>
    server.bindAsync('127.0.0.1:0', ServerCredentials.createInsecure(), (error, bound) =>
      error ? reject(error) : resolve(bound),
    ),
  );
  const url = `127.0.0.1:${await freePort()}`;
  const other = await createIntakeApp({ url, temporal: env.client, routerUrl: `127.0.0.1:${port}` });
  await other.listen();
  const target = connect(url);
  try {
    await run(target);
  } finally {
    target.close();
    await other.close();
    server.forceShutdown();
  }
}

test('passes the remaining deadline of the caller to the router', async () => {
  let received = 0;
  await withRouter(
    (call, callback) => {
      received = Number(call.getDeadline());
      callback(null, { navigatorTeam: 'breast-care' });
    },
    async (target) => {
      const deadline = Date.now() + 700;
      await submit(target, { report: report('R-6') }, deadline).catch(() => {});
      // gRPC sends the remaining time, so allow for a few milliseconds of travel.
      expect(Math.abs(received - deadline)).toBeLessThan(200);
    },
  );
});

test('falls back to the general team when the router is slow', async () => {
  await withRouter(
    () => {}, // never answers
    async (target) => {
      const started = Date.now();
      const reply = await submit(target, { report: report('R-7') });
      expect(reply).toMatchObject({ workflowId: 'referral-R-7', navigatorTeam: 'general' });
      expect(Date.now() - started).toBeLessThan(3_000);
    },
  );
});
