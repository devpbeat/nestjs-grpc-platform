import type { IncomingMessage, ServerResponse } from 'node:http';
import type { Payload, PayloadCodec } from '@temporalio/common';

// A codec server lets tools that do not have the key, such as the Temporal CLI, read and write
// encrypted payloads: they send payloads here, and get them back decoded or encoded. Anyone who can
// reach it can read every payload, so it must never be exposed outside the cluster.

const MAX_BODY_BYTES = 4 * 1024 * 1024;
/** Past this, a refused body is no longer read to the end: the connection is cut instead. */
const MAX_DISCARDED_BYTES = 16 * 1024 * 1024;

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

/**
 * Reads the whole body. A body that is too large is still read to the end and thrown away, so the
 * client can finish sending and then read the 413. Leaving a `for await` loop early would destroy
 * the connection while the client is still writing, and it would never see the answer.
 */
function readBody(request: IncomingMessage): Promise<string> {
  return new Promise((resolve, reject) => {
    const chunks: Buffer[] = [];
    let size = 0;
    request.on('data', (chunk: Buffer) => {
      size += chunk.length;
      if (size <= MAX_BODY_BYTES) chunks.push(chunk);
      if (size > MAX_DISCARDED_BYTES) request.destroy();
    });
    request.on('end', () =>
      size > MAX_BODY_BYTES ? reject(new TooLarge()) : resolve(Buffer.concat(chunks).toString()),
    );
    request.on('error', reject);
  });
}

export interface CodecServerOptions {
  /** The one browser address allowed to call, such as the Web UI's. Without it, no browser can. */
  allowedOrigin?: string;
}

/** Answers POST /encode and POST /decode, and the browser's preflight. Returns false for others. */
export async function handleCodecRequest(
  codec: PayloadCodec,
  request: IncomingMessage,
  response: ServerResponse,
  { allowedOrigin }: CodecServerOptions = {},
): Promise<boolean> {
  // The Web UI adds a query string, such as /decode?preserveStorageRefs=true.
  const path = new URL(request.url ?? '/', 'http://codec').pathname;
  const action = path === '/encode' ? 'encode' : path === '/decode' ? 'decode' : null;
  if (!action || (request.method !== 'POST' && request.method !== 'OPTIONS')) return false;

  // Browsers send the address of the page that makes the call. Tools like the Temporal CLI send none.
  const { origin } = request.headers;
  if (origin !== undefined && origin !== allowedOrigin) {
    // Any page the user has open could otherwise post here. It could not read the answer, but the
    // server would still do the work.
    response.writeHead(403, { connection: 'close' }).end('Origin not allowed');
    return true;
  }
  if (origin !== undefined) {
    response.setHeader('access-control-allow-origin', origin);
    response.setHeader('vary', 'origin');
  }
  if (request.method === 'OPTIONS') {
    // The preflight: the browser asks before sending JSON to another address.
    response.writeHead(204, {
      'access-control-allow-methods': 'POST',
      'access-control-allow-headers': 'content-type, x-namespace, authorization',
      'access-control-max-age': '600',
    });
    response.end();
    return true;
  }
  try {
    // In JSON, protobuf leaves out an empty list: a query without arguments sends `{}`.
    const { payloads = [] } = JSON.parse(await readBody(request)) as { payloads?: JsonPayload[] };
    const result = await codec[action](payloads.map(fromJson));
    response.writeHead(200, { 'content-type': 'application/json' });
    response.end(JSON.stringify({ payloads: result.map(toJson) }));
  } catch (error) {
    if (error instanceof TooLarge) {
      response.writeHead(413).end('Body too large');
    } else {
      // No details: they could tell a caller something about the key or the data.
      response.writeHead(400).end('Could not read the payloads');
    }
  }
  return true;
}
