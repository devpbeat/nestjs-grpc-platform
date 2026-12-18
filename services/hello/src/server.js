import { createHash, timingSafeEqual } from 'node:crypto';
import { createServer } from 'node:http';

const digest = (value) => createHash('sha256').update(value).digest();

function sendJson(response, status, body) {
  response.writeHead(status, { 'content-type': 'application/json' });
  response.end(JSON.stringify(body));
}

export function createApp({ greeting, apiToken }) {
  if (!greeting) throw new Error('GREETING is required');
  if (!apiToken) throw new Error('API_TOKEN is required');
  const expected = digest(`Bearer ${apiToken}`);

  return createServer((request, response) => {
    const { pathname } = new URL(request.url, 'http://localhost');

    if (pathname === '/') return sendJson(response, 200, { message: greeting });

    if (pathname === '/private') {
      const received = digest(request.headers.authorization ?? '');
      return timingSafeEqual(received, expected)
        ? sendJson(response, 200, { message: 'Token accepted' })
        : sendJson(response, 401, { message: 'Invalid token' });
    }

    return sendJson(response, 404, { message: 'Not found' });
  });
}
