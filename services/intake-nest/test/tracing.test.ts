import path from 'node:path';
import { trace } from '@opentelemetry/api';
import { InMemorySpanExporter, type ReadableSpan } from '@opentelemetry/sdk-trace-node';
import { Client } from '@temporalio/client';
import { OpenTelemetryWorkflowClientInterceptor } from '@temporalio/interceptors-opentelemetry-v2';
import { TestWorkflowEnvironment } from '@temporalio/testing';
import { Worker } from '@temporalio/worker';
import { afterAll, beforeAll, expect, test } from 'vitest';
// The real worker code: only a run through both services shows that the trace stays in one piece.
import { createActivities } from '../../../workflows/src/activities.js';
import { tracingOptions } from '../../../workflows/src/worker-tracing.js';
import { createIntakeApp } from '../src/app.js';
import { startTracing } from '../src/tracing.js';
import { connect, freePort, startRouter, submit } from './support.js';

const FAILURES = 2;
const report = {
  reportId: 'R-TRACE-1',
  patient: { familyName: 'Quixworth', givenName: 'Zebulina', birthDate: '1931-07-23' },
  primarySite: 'Lung',
  text: 'Microscopic xylophonic pattern',
};
const secrets = [...Object.values(report.patient), report.primarySite, report.text].map((value) =>
  value.toLowerCase(),
);

const exporter = new InMemorySpanExporter();
let spans: ReadableSpan[];

/** Every place of a span that can hold text. */
const textOf = ({ name, attributes, events, links, status, resource }: ReadableSpan): string =>
  JSON.stringify([name, attributes, events, links, status, resource.attributes]).toLowerCase();
const named = (name: string) => spans.filter((span) => span.name === name);
const only = (name: string): ReadableSpan => {
  expect(named(name), name).toHaveLength(1);
  return named(name)[0]!;
};

beforeAll(async () => {
  const tracing = startTracing('test', exporter)!;
  const env = await TestWorkflowEnvironment.createTimeSkipping();
  const url = `127.0.0.1:${await freePort()}`;
  const routerUrl = `127.0.0.1:${await freePort()}`;
  const router = await startRouter(routerUrl);
  const temporal = new Client({
    connection: env.connection,
    interceptors: { workflow: [new OpenTelemetryWorkflowClientInterceptor()] },
  });
  const app = await createIntakeApp({ url, temporal, routerUrl });
  await app.listen();

  let attempts = 0;
  const activities = createActivities({ save: async () => 'record-1', markNotified: async () => {} });
  const worker = await Worker.create({
    connection: env.nativeConnection,
    taskQueue: 'referrals',
    workflowsPath: path.resolve('../../workflows/src/workflows.ts'),
    activities: {
      ...activities,
      async matchPatient(mapped: Parameters<typeof activities.matchPatient>[0]) {
        attempts += 1;
        // The worst case: an error that quotes the whole record.
        if (attempts <= FAILURES) throw new Error(`no match for ${JSON.stringify([mapped, report])}`);
        return activities.matchPatient(mapped);
      },
    },
    ...tracingOptions(tracing),
  });
  const client = connect(url);
  try {
    await worker.runUntil(async () => {
      const { workflowId } = await submit(client, { report });
      await env.client.workflow.getHandle(workflowId).result();
    });
    await submit(client, { report: { ...report, patient: undefined } }).catch(() => {});
    await tracing.processor.forceFlush();
    spans = exporter.getFinishedSpans();
  } finally {
    client.close();
    await app.close();
    router.stop();
    await env.teardown();
  }
}, 180_000);

afterAll(() => trace.disable());

test('one trace covers intake, the router call, the workflow and every activity', () => {
  const [accepted] = named('referrals.intake.v1.IntakeService/SubmitReport');
  const { traceId } = accepted!.spanContext();
  // [child, parent] pairs: each link crosses a process or the Temporal server.
  const links: [string, string][] = [
    ['referrals.router.v1.RouterService/RouteReferral', accepted!.name],
    ['StartWorkflow:importReport', accepted!.name],
    ['RunWorkflow:importReport', 'StartWorkflow:importReport'],
    ['StartActivity:upload', 'RunWorkflow:importReport'],
  ];
  for (const step of ['upload', 'map', 'validate', 'commit', 'reconcile', 'notifyNavigator'])
    links.push([`RunActivity:${step}`, `StartActivity:${step}`]);
  for (const [child, parent] of links) {
    const parentId = parent === accepted!.name ? accepted!.spanContext().spanId : only(parent).spanContext().spanId;
    expect(only(child).spanContext().traceId, child).toBe(traceId);
    expect(only(child).parentSpanContext?.spanId, child).toBe(parentId);
  }
});

test('every retry is a separate span, and the failed ones are errors', () => {
  const attempts = named('RunActivity:matchPatient');
  expect(attempts.map(({ attributes, status }) => [attributes['temporal.attempt'], status.code])).toEqual([
    [1, 2],
    [2, 2],
    [3, 1],
  ]);
  expect(new Set(attempts.map((span) => span.spanContext().spanId)).size).toBe(3);
  const parent = only('StartActivity:matchPatient').spanContext();
  for (const attempt of attempts) {
    expect(attempt.spanContext().traceId).toBe(parent.traceId);
    expect(attempt.parentSpanContext?.spanId).toBe(parent.spanId);
  }
  expect(attempts[0]!.events[0]?.attributes).toEqual({ 'exception.type': 'Error' });
});

test('no span holds patient fields or report text', () => {
  expect(spans.length).toBeGreaterThan(15);
  for (const span of spans)
    for (const secret of secrets) expect(textOf(span), span.name).not.toContain(secret);
});

test('a rejected report is recorded but is not a failure of intake', () => {
  const rejected = named('referrals.intake.v1.IntakeService/SubmitReport')[1]!;
  expect(rejected.attributes).toEqual({ 'rpc.response.status_code': 'INVALID_ARGUMENT' });
  expect(rejected.status.code).toBe(0);
});
