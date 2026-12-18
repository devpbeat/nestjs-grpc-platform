import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { createApp } from '../src/server.js';

let app;
let url;
let ready = true;
let databaseUp = true;
let count = 0;

const visits = {
  async record() {
    if (!databaseUp) throw new Error('database is down');
    count += 1;
  },
  async count() {
    if (!databaseUp) throw new Error('database is down');
    return count;
  },
};

before(async () => {
  app = createApp({ greeting: 'Hello from a test', apiToken: 'test-token', isReady: () => ready, visits });
  await new Promise((resolve) => app.listen(0, '127.0.0.1', resolve));
  url = `http://127.0.0.1:${app.address().port}`;
});

after(() => app.close());

test('returns the configured greeting', async () => {
  const response = await fetch(url);
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { message: 'Hello from a test' });
});

test('rejects a missing or wrong token', async () => {
  assert.equal((await fetch(`${url}/private`)).status, 401);
  const headers = { authorization: 'Bearer wrong' };
  assert.equal((await fetch(`${url}/private`, { headers })).status, 401);
});

test('accepts the configured token', async () => {
  const headers = { authorization: 'Bearer test-token' };
  const response = await fetch(`${url}/private`, { headers });
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { message: 'Token accepted' });
});

test('stays live while it is not ready', async () => {
  assert.equal((await fetch(`${url}/health/ready`)).status, 200);
  ready = false;
  try {
    assert.equal((await fetch(`${url}/health/ready`)).status, 503);
    assert.equal((await fetch(`${url}/health/live`)).status, 200);
  } finally {
    ready = true;
  }
});

test('records and counts visits', async () => {
  const created = await fetch(`${url}/visits`, { method: 'POST' });
  assert.equal(created.status, 201);
  assert.deepEqual(await (await fetch(`${url}/visits`)).json(), { visits: 1 });
});

test('a database failure affects only the routes that need it', async (t) => {
  t.mock.method(console, 'error', () => {});
  databaseUp = false;
  try {
    assert.equal((await fetch(`${url}/visits`)).status, 503);
    assert.equal((await fetch(url)).status, 200);
    assert.equal((await fetch(`${url}/health/ready`)).status, 200);
  } finally {
    databaseUp = true;
  }
});

test('returns 404 for an unknown path', async () => {
  assert.equal((await fetch(`${url}/missing`)).status, 404);
});

test('refuses to start without a token', () => {
  assert.throws(() => createApp({ greeting: 'Hello', apiToken: '' }), /API_TOKEN/);
});
