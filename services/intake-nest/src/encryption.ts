import { createCipheriv, createDecipheriv, randomBytes } from 'node:crypto';
import type { Payload, PayloadCodec } from '@temporalio/common';
// A CommonJS package: Node only offers its default export to ES modules like this one.
import proto from '@temporalio/proto';
const { temporal } = proto;

// Temporal stores every workflow input, result, signal and query answer in its history. This codec
// encrypts them before they leave the process, so the Temporal server only ever stores ciphertext.
// A copy of workflows/src/encryption.ts: keep both the same. Both decrypt the same example in
// workflows/test/fixtures/encrypted-payload.json.

const ENCODING = 'binary/encrypted';
const KEY_ID = 'encryption-key-id';
const IV_BYTES = 12;
const TAG_BYTES = 16;
const PayloadMessage = temporal.api.common.v1.Payload;

const bytes = (value: string) => Buffer.from(value);
const text = (value?: Uint8Array | null) => Buffer.from(value ?? []).toString();

export class EncryptionCodec implements PayloadCodec {
  /**
   * @param keys every key that may have encrypted a stored payload, by ID; each one 32 bytes
   * @param currentKeyId the key that encrypts new payloads
   */
  constructor(
    private readonly keys: ReadonlyMap<string, Buffer>,
    private readonly currentKeyId: string,
  ) {
    for (const [id, key] of keys) {
      if (key.length !== 32) throw new Error(`Encryption key "${id}" must be 32 bytes`);
    }
    if (!keys.has(currentKeyId)) throw new Error(`Encryption key "${currentKeyId}" is missing`);
  }

  /** Reads ENCRYPTION_KEY_ID and every ENCRYPTION_KEY_<id>, in base64, from the environment. */
  static fromEnv(env: NodeJS.ProcessEnv = process.env): EncryptionCodec {
    const currentKeyId = env.ENCRYPTION_KEY_ID;
    if (!currentKeyId) throw new Error('ENCRYPTION_KEY_ID is required: run make encryption-key');
    const keys = new Map<string, Buffer>();
    for (const [name, value] of Object.entries(env)) {
      const id = /^ENCRYPTION_KEY_(\d+)$/.exec(name)?.[1];
      if (id && value) keys.set(id, Buffer.from(value, 'base64'));
    }
    return new EncryptionCodec(keys, currentKeyId);
  }

  async encode(payloads: Payload[]): Promise<Payload[]> {
    const key = this.keys.get(this.currentKeyId)!;
    return payloads.map((payload) => {
      // AES-GCM needs a new IV for every message, and it adds a tag that detects any change.
      const iv = randomBytes(IV_BYTES);
      const cipher = createCipheriv('aes-256-gcm', key, iv);
      const inner = PayloadMessage.encode(payload).finish();
      return {
        metadata: { encoding: bytes(ENCODING), [KEY_ID]: bytes(this.currentKeyId) },
        data: Buffer.concat([iv, cipher.update(inner), cipher.final(), cipher.getAuthTag()]),
      };
    });
  }

  async decode(payloads: Payload[]): Promise<Payload[]> {
    return payloads.map((payload) => {
      // Payloads stored before encryption was turned on stay readable.
      if (text(payload.metadata?.encoding) !== ENCODING) return payload;
      const id = text(payload.metadata?.[KEY_ID]);
      const key = this.keys.get(id);
      if (!key) throw new Error(`No encryption key "${id}": it was removed too early`);
      const data = Buffer.from(payload.data ?? []);
      if (data.length < IV_BYTES + TAG_BYTES) throw new Error('Encrypted payload is too short');
      const decipher = createDecipheriv('aes-256-gcm', key, data.subarray(0, IV_BYTES), {
        authTagLength: TAG_BYTES,
      });
      decipher.setAuthTag(data.subarray(data.length - TAG_BYTES));
      const inner = Buffer.concat([
        decipher.update(data.subarray(IV_BYTES, data.length - TAG_BYTES)),
        decipher.final(),
      ]);
      return PayloadMessage.decode(inner);
    });
  }
}
