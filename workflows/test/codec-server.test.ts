import { Agent, createServer, request as send, type Server } from 'node:http';
import type { AddressInfo } from 'node:net';
import { defaultPayloadConverter, type Payload } from '@temporalio/common';
import { afterAll, beforeAll, expect, test } from 'vitest';
import { handleCodecRequest } from '../src/codec-server';
import { EncryptionCodec } from '../src/encryption';

const codec = new EncryptionCodec(new Map([['1', Buffer.alloc(32, 1)]]), '1');
const UI = 'http://localhost:8233';
let server: Server;
let url: string;

beforeAll(async () => {
  server = createServer(async (request, response) => {
    const handled = await handleCodecRequest(codec, request, response, { allowedOrigin: UI });
    if (!handled) response.writeHead(200).end('ready');
  });
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
  url = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
});

afterAll(() => new Promise((resolve) => server.close(resolve)));

/** The JSON form of a payload that the Temporal CLI and Web UI send: every value in base64. */
function toJson(payload: Payload) {
  const metadata = Object.entries(payload.metadata ?? {}).map(([name, value]) => [
    name,
    Buffer.from(value).toString('base64'),
  ]);
  return { metadata: Object.fromEntries(metadata), data: Buffer.from(payload.data ?? []).toString('base64') };
}

const post = (path: string, body: unknown) =>
  fetch(`${url}${path}`, { method: 'POST', body: JSON.stringify(body), headers: { 'content-type': 'application/json' } });

test('encodes and decodes payloads in the JSON form of the Temporal CLI', async () => {
  const original = toJson(defaultPayloadConverter.toPayload({ familyName: 'Example' }) as Payload);
  const encoded = await (await post('/encode', { payloads: [original] })).json();
  expect(Buffer.from(encoded.payloads[0].metadata.encoding, 'base64').toString()).toBe('binary/encrypted');
  expect(JSON.stringify(encoded)).not.toContain(original.data);

  const decoded = await (await post('/decode', encoded)).json();
  expect(decoded).toEqual({ payloads: [original] });
});

test('ignores the query string the Web UI adds', async () => {
  const response = await post('/decode?preserveStorageRefs=true', {});
  expect(response.status).toBe(200);
  expect(await response.json()).toEqual({ payloads: [] });
});

test('accepts a body without payloads: in JSON, protobuf leaves out an empty list', async () => {
  // A query without arguments sends exactly this.
  for (const path of ['/encode', '/decode']) {
    const response = await post(path, {});
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({ payloads: [] });
  }
});

test('answers 400 for a body it cannot read, without details', async () => {
  const response = await post('/decode', { payloads: [{ metadata: { encoding: Buffer.from('binary/encrypted').toString('base64') }, data: 'AAAA' }] });
  expect(response.status).toBe(400);
  expect(await response.text()).toBe('Could not read the payloads');
  expect((await fetch(`${url}/decode`, { method: 'POST', body: 'not json' })).status).toBe(400);
});

/** Sends a POST over one shared connection and resolves with the status, or with the error. */
function postOn(agent: Agent, path: string, body: string): Promise<number | string> {
  return new Promise((resolve) => {
    const call = send(`${url}${path}`, { method: 'POST', agent, timeout: 3000 }, (response) => {
      response.resume();
      response.on('end', () => resolve(response.statusCode ?? 0));
    });
    call.on('timeout', () => call.destroy(new Error('timeout')));
    call.on('error', (error) => resolve(error.message));
    call.end(body);
  });
}

test('refuses bodies over 4 MiB, and the connection does not hang afterwards', async () => {
  const agent = new Agent({ keepAlive: true, maxSockets: 1 });
  expect(await postOn(agent, '/decode', 'x'.repeat(5 * 1024 * 1024))).toBe(413);
  expect(await postOn(agent, '/decode', '{}')).toBe(200);
  agent.destroy();
}, 10_000);

test('leaves every other request to the readiness probe', async () => {
  expect(await (await fetch(`${url}/`)).text()).toBe('ready');
  expect(await (await fetch(`${url}/decode`)).text()).toBe('ready');
});

test('cuts the connection instead of reading a huge body to the end', async () => {
  const agent = new Agent({ keepAlive: true, maxSockets: 1 });
  expect(typeof (await postOn(agent, '/decode', 'x'.repeat(17 * 1024 * 1024)))).toBe('string');
  agent.destroy();
}, 10_000);

// A browser asks first (a preflight), because the Web UI and the codec server have different
// addresses. Only the Web UI's address gets an answer it can use.
const preflight = (origin: string) =>
  fetch(`${url}/decode`, {
    method: 'OPTIONS',
    headers: {
      origin,
      'access-control-request-method': 'POST',
      'access-control-request-headers': 'content-type,x-namespace',
    },
  });

test('lets the Web UI call it from the browser', async () => {
  const allowed = await preflight(UI);
  expect(allowed.status).toBe(204);
  expect(allowed.headers.get('access-control-allow-origin')).toBe(UI);
  expect(allowed.headers.get('access-control-allow-methods')).toBe('POST');
  expect(allowed.headers.get('access-control-allow-headers')).toContain('x-namespace');

  const response = await fetch(`${url}/decode`, {
    method: 'POST',
    body: '{}',
    headers: { origin: UI, 'content-type': 'application/json' },
  });
  expect(response.status).toBe(200);
  expect(response.headers.get('access-control-allow-origin')).toBe(UI);
});

test('refuses pages from any other address', async () => {
  const other = await preflight('https://example.com');
  expect(other.status).toBe(403);
  expect(other.headers.get('access-control-allow-origin')).toBeNull();

  // A plain POST needs no preflight, so the server itself must refuse it.
  const response = await fetch(`${url}/decode`, {
    method: 'POST',
    body: '{}',
    headers: { origin: 'https://example.com', 'content-type': 'text/plain' },
  });
  expect(response.status).toBe(403);
});

test('refuses every browser when no address is allowed', async () => {
  const closed = createServer(async (request, response) => {
    if (!(await handleCodecRequest(codec, request, response))) response.writeHead(200).end('ready');
  });
  await new Promise<void>((resolve) => closed.listen(0, '127.0.0.1', resolve));
  const address = `http://127.0.0.1:${(closed.address() as AddressInfo).port}`;
  const response = await fetch(`${address}/decode`, { method: 'POST', body: '{}', headers: { origin: UI } });
  expect(response.status).toBe(403);
  // Tools such as the Temporal CLI send no Origin header and are not affected.
  expect((await fetch(`${address}/decode`, { method: 'POST', body: '{}' })).status).toBe(200);
  await new Promise((resolve) => closed.close(resolve));
});
