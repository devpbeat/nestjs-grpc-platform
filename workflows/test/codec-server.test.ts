import { Agent, createServer, request as send, type Server } from 'node:http';
import type { AddressInfo } from 'node:net';
import { defaultPayloadConverter, type Payload } from '@temporalio/common';
import { afterAll, beforeAll, expect, test } from 'vitest';
import { handleCodecRequest } from '../src/codec-server';
import { EncryptionCodec } from '../src/encryption';

const codec = new EncryptionCodec(new Map([['1', Buffer.alloc(32, 1)]]), '1');
let server: Server;
let url: string;

beforeAll(async () => {
  server = createServer(async (request, response) => {
    if (!(await handleCodecRequest(codec, request, response))) response.writeHead(200).end('ready');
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
