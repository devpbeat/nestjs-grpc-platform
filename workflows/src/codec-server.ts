import type { IncomingMessage, ServerResponse } from 'node:http';
import type { Payload, PayloadCodec } from '@temporalio/common';

// A codec server lets tools that do not have the key, such as the Temporal CLI, read and write
// encrypted payloads: they send payloads here, and get them back decoded or encoded. Anyone who can
// reach it can read every payload, so it must never be exposed outside the cluster.

const MAX_BODY_BYTES = 4 * 1024 * 1024;

/** A payload as the Temporal CLI and Web UI send it: every value in base64. */
interface JsonPayload {
  metadata?: Record<string, string>;
  data?: string;
}

const fromJson = ({ metadata = {}, data = '' }: JsonPayload): Payload => ({
  metadata: Object.fromEntries(
    Object.entries(metadata).map(([name, value]) => [name, Buffer.from(value, 'base64')]),
  ),
  data: Buffer.from(data, 'base64'),
});

const toJson = ({ metadata, data }: Payload): JsonPayload => ({
  metadata: Object.fromEntries(
    Object.entries(metadata ?? {}).map(([name, value]) => [name, Buffer.from(value).toString('base64')]),
  ),
  data: Buffer.from(data ?? []).toString('base64'),
});

class TooLarge extends Error {}

async function readBody(request: IncomingMessage): Promise<string> {
  const chunks: Buffer[] = [];
  let size = 0;
  for await (const chunk of request) {
    size += chunk.length;
    if (size > MAX_BODY_BYTES) throw new TooLarge();
    chunks.push(chunk);
  }
  return Buffer.concat(chunks).toString();
}

/** Answers POST /encode and POST /decode. Returns false for any other request. */
export async function handleCodecRequest(
  codec: PayloadCodec,
  request: IncomingMessage,
  response: ServerResponse,
): Promise<boolean> {
  const action = request.url === '/encode' ? 'encode' : request.url === '/decode' ? 'decode' : null;
  if (!action || request.method !== 'POST') return false;
  try {
    // In JSON, protobuf leaves out an empty list: a query without arguments sends `{}`.
    const { payloads = [] } = JSON.parse(await readBody(request)) as { payloads?: JsonPayload[] };
    const result = await codec[action](payloads.map(fromJson));
    response.writeHead(200, { 'content-type': 'application/json' });
    response.end(JSON.stringify({ payloads: result.map(toJson) }));
  } catch (error) {
    if (error instanceof TooLarge) {
      // The rest of the body is still arriving: close the connection, or the next request on it hangs.
      response.writeHead(413, { connection: 'close' }).end('Body too large');
    } else {
      // No details: they could tell a caller something about the key or the data.
      response.writeHead(400).end('Could not read the payloads');
    }
  }
  return true;
}
