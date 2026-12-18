import { createServer, type AddressInfo } from 'node:net';
import { credentials, loadPackageDefinition, status, type ServiceError } from '@grpc/grpc-js';
import { loadSync } from '@grpc/proto-loader';
import type { INestMicroservice } from '@nestjs/common';
import { Client, Connection } from '@temporalio/client';
import { defaultPayloadConverter } from '@temporalio/common';
import { TestWorkflowEnvironment } from '@temporalio/testing';
import { afterAll, beforeAll, expect, test } from 'vitest';
import { createIntakeApp, PROTO_FILE, PROTO_ROOT } from '../src/app.js';
import type { Report, SubmitReportResponse } from '../src/generated/referrals/intake/v1/intake.js';

let env: TestWorkflowEnvironment;
let app: INestMicroservice;
let client: any;

async function freePort(): Promise<number> {
  const server = createServer();
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address() as AddressInfo;
  await new Promise((resolve) => server.close(resolve));
  return port;
}

function connect(url: string): any {
  const definition = loadSync(PROTO_FILE, { includeDirs: [PROTO_ROOT] });
  const proto: any = loadPackageDefinition(definition);
  return new proto.referrals.intake.v1.IntakeService(url, credentials.createInsecure());
}

function submit(target: any, request: unknown): Promise<SubmitReportResponse> {
  return new Promise((resolve, reject) => {
    const deadline = Date.now() + 15_000;
    target.submitReport(request, { deadline }, (error: ServiceError | null, reply: SubmitReportResponse) =>
      error ? reject(error) : resolve(reply),
    );
  });
}

beforeAll(async () => {
  env = await TestWorkflowEnvironment.createTimeSkipping();
  const url = `127.0.0.1:${await freePort()}`;
  app = await createIntakeApp({ url, temporal: env.client });
  await app.listen();
  client = connect(url);
}, 120_000);

afterAll(async () => {
  client?.close();
  await app?.close();
  await env?.teardown();
});

const report = (reportId: string): Report => ({
  reportId,
  patient: { familyName: 'Example', givenName: 'Ada', birthDate: '1970-01-01' },
  primarySite: 'Breast',
  text: 'Synthetic report',
});

test('starts the import workflow with the report', async () => {
  const reply = await submit(client, { report: report('R-1') });
  expect(reply).toMatchObject({ workflowId: 'referral-R-1' });

  const handle = env.client.workflow.getHandle('referral-R-1');
  expect(await handle.describe()).toMatchObject({ type: 'importReport', taskQueue: 'referrals' });
  const { events } = await handle.fetchHistory();
  const input = events?.[0]?.workflowExecutionStartedEventAttributes?.input?.payloads?.[0];
  expect(defaultPayloadConverter.fromPayload(input!)).toEqual(report('R-1'));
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

test('accepts a report without a birth date', async () => {
  const input = report('R-4');
  input.patient!.birthDate = '';
  expect(await submit(client, { report: input })).toMatchObject({ workflowId: 'referral-R-4' });
});

test('returns UNAVAILABLE within seconds when Temporal cannot be reached', async () => {
  const url = `127.0.0.1:${await freePort()}`;
  // Nothing listens on port 1.
  const connection = Connection.lazy({ address: '127.0.0.1:1' });
  const other = await createIntakeApp({ url, temporal: new Client({ connection }) });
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
