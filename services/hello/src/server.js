import { createHash, timingSafeEqual } from 'node:crypto';
import { createServer } from 'node:http';

const digest = (value) => createHash('sha256').update(value).digest();

function sendJson(response, status, body) {
  response.writeHead(status, { 'content-type': 'application/json' });
  response.end(JSON.stringify(body));
}

export function createApp({ greeting, apiToken, isReady = () => true, visits }) {
  if (!greeting) throw new Error('GREETING is required');
  if (!apiToken) throw new Error('API_TOKEN is required');
  const expected = digest(`Bearer ${apiToken}`);

  async function handleVisits(request, response) {
    try {
      if (request.method === 'POST') {
        await visits.record();
        return sendJson(response, 201, { message: 'Visit recorded' });
      }
      return sendJson(response, 200, { visits: await visits.count() });
    } catch (error) {
      console.error('visits query failed:', error.message);
      return sendJson(response, 503, { message: 'Database unavailable' });
    }
  }

  return createServer((request, response) => {
    const { pathname } = new URL(request.url, 'http://localhost');

    if (pathname === '/') return sendJson(response, 200, { message: greeting });

    // Liveness: can this process answer at all? It must not check dependencies.
    if (pathname === '/health/live') return sendJson(response, 200, { status: 'live' });

    // Readiness: should this Pod receive traffic right now?
    if (pathname === '/health/ready') {
      return isReady()
        ? sendJson(response, 200, { status: 'ready' })
        : sendJson(response, 503, { status: 'not ready' });
    }

    if (pathname === '/visits') return handleVisits(request, response);

    if (pathname === '/private') {
      const received = digest(request.headers.authorization ?? '');
      return timingSafeEqual(received, expected)
        ? sendJson(response, 200, { message: 'Token accepted' })
        : sendJson(response, 401, { message: 'Invalid token' });
    }

    return sendJson(response, 404, { message: 'Not found' });
  });
}
