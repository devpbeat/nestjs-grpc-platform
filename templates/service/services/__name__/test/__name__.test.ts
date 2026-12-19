import { createServer, type AddressInfo } from 'node:net';
import { credentials, loadPackageDefinition, status, type ServiceError } from '@grpc/grpc-js';
import { loadSync } from '@grpc/proto-loader';
import type { INestMicroservice } from '@nestjs/common';
import { protoPath as HEALTH_PROTO_FILE } from 'grpc-health-check';
import { afterAll, beforeAll, expect, test } from 'vitest';
import { create__Name__App, PROTO_FILE, PROTO_ROOT } from '../src/app.js';
import { registry } from '../src/metrics.js';

let app: INestMicroservice;
let client: any;
let health: any;

async function freePort(): Promise<number> {
  const server = createServer();
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address() as AddressInfo;
  await new Promise((resolve) => server.close(resolve));
  return port;
}

function load(file: string): any {
  return loadPackageDefinition(loadSync(file, { includeDirs: [PROTO_ROOT] }));
}

function call(target: any, method: string, request: unknown): Promise<any> {
  return new Promise((resolve, reject) => {
    target[method](request, { deadline: Date.now() + 5_000 }, (error: ServiceError | null, reply: unknown) =>
      error ? reject(error) : resolve(reply),
    );
  });
}

beforeAll(async () => {
  const url = `127.0.0.1:${await freePort()}`;
  app = await create__Name__App(url);
  await app.listen();
  client = new (load(PROTO_FILE).referrals.__name__.v1.__Name__Service)(url, credentials.createInsecure());
  health = new (load(HEALTH_PROTO_FILE).grpc.health.v1.Health)(url, credentials.createInsecure());
});

afterAll(async () => {
  client?.close();
  health?.close();
  await app?.close();
});

test('answers a ping', async () => {
  expect(await call(client, 'ping', { message: 'hello' })).toEqual({ message: 'hello' });
});

test('rejects an empty message', async () => {
  const error = await call(client, 'ping', {}).catch((e) => e);
  expect(error).toMatchObject({ code: status.INVALID_ARGUMENT, details: 'message is required' });
});

test('tells Kubernetes that it is healthy', async () => {
  expect(await call(health, 'check', {})).toMatchObject({ status: 1 }); // SERVING
});

test('measures calls by method and status code', async () => {
  await call(client, 'ping', { message: 'hello' });
  await call(client, 'ping', {}).catch(() => {});
  const metrics = await registry.metrics();
  for (const code of ['OK', 'INVALID_ARGUMENT']) {
    expect(metrics).toMatch(
      new RegExp(`grpc_server_handling_seconds_count\\{grpc_method="ping",grpc_code="${code}"\\} [1-9]`),
    );
  }
});
