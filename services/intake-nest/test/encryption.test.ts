import { readFile } from 'node:fs/promises';
import { defaultPayloadConverter, type Payload } from '@temporalio/common';
import { expect, test } from 'vitest';
import { EncryptionCodec } from '../src/encryption.js';

test('decrypts the example the worker also decrypts, so both copies of the codec agree', async () => {
  const example = JSON.parse(
    await readFile(new URL('../../../workflows/test/fixtures/encrypted-payload.json', import.meta.url), 'utf8'),
  );
  const codec = new EncryptionCodec(new Map([[example.keyId, Buffer.from(example.key, 'base64')]]), example.keyId);
  const metadata = Object.entries(example.payload.metadata as Record<string, string>).map(([name, value]) => [
    name,
    Buffer.from(value, 'base64'),
  ]);
  const [decoded] = await codec.decode([
    { metadata: Object.fromEntries(metadata), data: Buffer.from(example.payload.data, 'base64') },
  ]);
  expect(defaultPayloadConverter.fromPayload(decoded!)).toEqual(example.value);
});

test('encrypts what it sends to Temporal', async () => {
  const codec = EncryptionCodec.fromEnv({ ENCRYPTION_KEY_ID: '1', ENCRYPTION_KEY_1: Buffer.alloc(32, 1).toString('base64') });
  const [encrypted] = await codec.encode([defaultPayloadConverter.toPayload({ familyName: 'Example' }) as Payload]);
  expect(Buffer.from(encrypted!.metadata!.encoding!).toString()).toBe('binary/encrypted');
  expect(Buffer.from(encrypted!.data!).toString()).not.toContain('Example');
  expect(() => EncryptionCodec.fromEnv({})).toThrow('ENCRYPTION_KEY_ID is required');
});
