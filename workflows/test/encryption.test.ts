import { readFile } from 'node:fs/promises';
import path from 'node:path';
import { defaultPayloadConverter, type Payload } from '@temporalio/common';
import { TestWorkflowEnvironment } from '@temporalio/testing';
import { Worker } from '@temporalio/worker';
import { afterAll, beforeAll, describe, expect, test } from 'vitest';
import { createActivities } from '../src/activities';
import { EncryptionCodec } from '../src/encryption';
import { TASK_QUEUE, type Report } from '../src/types';
import { importReport } from '../src/workflows';

const key = (byte: number) => Buffer.alloc(32, byte);
const codec = new EncryptionCodec(new Map([['1', key(1)]]), '1');
const text = (bytes?: Uint8Array | null) => Buffer.from(bytes ?? []).toString();
const plain = (value: unknown) => defaultPayloadConverter.toPayload(value) as Payload;
const valueOf = (payload: Payload) => defaultPayloadConverter.fromPayload(payload);
const encodeOne = async (with_: EncryptionCodec, payload: Payload) => (await with_.encode([payload]))[0]!;
const decodeOne = async (with_: EncryptionCodec, payload: Payload) => (await with_.decode([payload]))[0]!;

test('encrypts a payload so that only the codec can read it', async () => {
  const original = plain({ familyName: 'Example' });
  const encrypted = await encodeOne(codec, original);

  expect(text(encrypted.metadata?.encoding)).toBe('binary/encrypted');
  expect(text(encrypted.metadata?.['encryption-key-id'])).toBe('1');
  expect(text(encrypted.data)).not.toContain('Example');
  const decoded = await decodeOne(codec, encrypted);
  expect(valueOf(decoded)).toEqual({ familyName: 'Example' });
});

test('encrypts the same value differently each time', async () => {
  const first = await encodeOne(codec, plain('same'));
  const second = await encodeOne(codec, plain('same'));
  expect(text(first.data)).not.toBe(text(second.data));
});

test('passes plain payloads through, so workflows started before encryption still finish', async () => {
  const original = plain({ familyName: 'Example' });
  expect(await codec.decode([original])).toEqual([original]);
});

test('rejects a payload that was changed after it was encrypted', async () => {
  const encrypted = await encodeOne(codec, plain('value'));
  const data = Buffer.from(encrypted.data!);
  data.writeUInt8(data.readUInt8(data.length - 1) ^ 1, data.length - 1);
  await expect(codec.decode([{ ...encrypted, data }])).rejects.toThrow();
});

test('rejects encrypted data too short to hold the IV and the tag', async () => {
  const encrypted = await encodeOne(codec, plain('value'));
  await expect(decodeOne(codec, { ...encrypted, data: Buffer.alloc(27) })).rejects.toThrow('too short');
});

test('reads payloads of an older key after the key is rotated', async () => {
  const old = await encodeOne(codec, plain('value'));
  const rotated = new EncryptionCodec(new Map([['1', key(1)], ['2', key(2)]]), '2');

  expect(valueOf(await decodeOne(rotated, old))).toBe('value');
  const fresh = await encodeOne(rotated, plain('value'));
  expect(text(fresh.metadata?.['encryption-key-id'])).toBe('2');
  await expect(codec.decode([fresh])).rejects.toThrow('No encryption key "2"');
});

test('reads its keys from the environment and refuses to start without them', () => {
  const env = { ENCRYPTION_KEY_ID: '1', ENCRYPTION_KEY_1: key(1).toString('base64') };
  expect(EncryptionCodec.fromEnv(env)).toBeInstanceOf(EncryptionCodec);

  expect(() => EncryptionCodec.fromEnv({})).toThrow('ENCRYPTION_KEY_ID is required');
  expect(() => EncryptionCodec.fromEnv({ ENCRYPTION_KEY_ID: '2', ENCRYPTION_KEY_1: env.ENCRYPTION_KEY_1 })).toThrow(
    'Encryption key "2" is missing',
  );
  expect(() => EncryptionCodec.fromEnv({ ENCRYPTION_KEY_ID: '1', ENCRYPTION_KEY_1: 'c2hvcnQ=' })).toThrow(
    'must be 32 bytes',
  );
});

test('decrypts the shared example, which intake also checks with its copy of the codec', async () => {
  const example = JSON.parse(await readFile(path.join(__dirname, 'fixtures/encrypted-payload.json'), 'utf8'));
  const shared = new EncryptionCodec(new Map([[example.keyId, Buffer.from(example.key, 'base64')]]), example.keyId);
  const decoded = await decodeOne(shared, {
      metadata: Object.fromEntries(
        Object.entries(example.payload.metadata as Record<string, string>).map(([name, value]) => [
          name,
          Buffer.from(value, 'base64'),
        ]),
      ),
      data: Buffer.from(example.payload.data, 'base64'),
  });
  expect(defaultPayloadConverter.fromPayload(decoded)).toEqual(example.value);
});

/** Bytes in a fetched history are either Uint8Array or base64 text. */
const asText = (value: unknown) =>
  (typeof value === 'string' ? Buffer.from(value, 'base64') : Buffer.from(value as Uint8Array)).toString();

/** Every payload anywhere in a history: objects with metadata and data. */
function payloadsIn(node: unknown): { metadata: Record<string, unknown>; data: unknown }[] {
  if (!node || typeof node !== 'object' || node instanceof Uint8Array) return [];
  const here = 'metadata' in node && 'data' in node ? [node as never] : [];
  return [...here, ...Object.values(node).flatMap(payloadsIn)];
}

describe('with a Temporal server', () => {
  let env: TestWorkflowEnvironment;
  beforeAll(async () => {
    env = await TestWorkflowEnvironment.createTimeSkipping({
      client: { dataConverter: { payloadCodecs: [codec] } },
    });
  }, 120_000);
  afterAll(async () => {
    await env?.teardown();
  });

  test('the history holds no report data, and the workflow still works', async () => {
    const report: Report = {
      reportId: 'R-ENC',
      patient: { familyName: 'Example', givenName: 'Ada', birthDate: '1970-01-01' },
      primarySite: 'breast',
      text: 'Synthetic report',
    };
    const worker = await Worker.create({
      connection: env.nativeConnection,
      taskQueue: TASK_QUEUE,
      workflowsPath: path.join(__dirname, '../src/workflows.ts'),
      activities: createActivities({ async save() { return 'record-R-ENC'; }, async markNotified() {} }),
      dataConverter: { payloadCodecs: [codec] },
    });
    const result = await worker.runUntil(async () => {
      const handle = await env.client.workflow.start(importReport, {
        args: [report],
        taskQueue: TASK_QUEUE,
        workflowId: 'referral-R-ENC',
      });
      return { value: await handle.result(), history: await handle.fetchHistory() };
    });

    expect(result.value).toMatchObject({ status: 'imported', recordId: 'record-R-ENC' });
    // The history as the server stores it: every payload is encrypted, and no name appears anywhere.
    const payloads = payloadsIn(result.history);
    expect(payloads.length).toBeGreaterThan(10);
    for (const { metadata, data } of payloads) {
      expect(asText(metadata.encoding)).toBe('binary/encrypted');
      expect(asText(data)).not.toContain('Example');
    }
  }, 60_000);
});
