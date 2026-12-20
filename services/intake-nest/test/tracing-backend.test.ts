import { once } from 'node:events';
import { createServer, type AddressInfo, type Socket } from 'node:net';
import { afterEach, expect, test, vi } from 'vitest';
import { createIntakeApp } from '../src/app.js';
import type { TemporalClient } from '../src/intake.controller.js';
import { startTracing } from '../src/tracing.js';
import { connect, freePort, report, submit } from './support.js';

afterEach(() => vi.unstubAllEnvs());

/** Temporal and the router are not under test here. */
const temporal = {
  workflow: { start: async () => ({}) },
  withDeadline: (_deadline: number, run: () => Promise<unknown>) => run(),
} as unknown as TemporalClient;

test('tracing is off without an endpoint', () => {
  vi.stubEnv('OTEL_EXPORTER_OTLP_ENDPOINT', undefined);
  expect(startTracing('intake')).toBeUndefined();
});

test('a backend that never answers slows down neither calls nor the shutdown', async () => {
  const sockets: Socket[] = [];
  const backend = createServer((socket) => void sockets.push(socket)).listen(0, '127.0.0.1');
  await once(backend, 'listening');
  vi.stubEnv('OTEL_EXPORTER_OTLP_ENDPOINT', `http://127.0.0.1:${(backend.address() as AddressInfo).port}`);

  const url = `127.0.0.1:${await freePort()}`;
  const app = await createIntakeApp({
    url,
    temporal,
    routerUrl: '127.0.0.1:1',
    tracing: startTracing('intake'),
  });
  await app.listen();
  const client = connect(url);
  try {
    const started = Date.now();
    for (let n = 0; n < 20; n += 1) await submit(client, { report: report(`R-${n}`) });
    expect(Date.now() - started).toBeLessThan(2_000);
  } finally {
    client.close();
    const started = Date.now();
    await app.close();
    expect(Date.now() - started).toBeLessThan(4_000);
  }
  // Proves that the shutdown did try to send the last spans.
  expect(sockets.length).toBeGreaterThan(0);
  for (const socket of sockets) socket.destroy();
  backend.close();
}, 30_000);
