import { afterEach, expect, test, vi } from 'vitest';

afterEach(() => {
  vi.unstubAllEnvs();
  vi.resetModules();
});

async function taskQueue(): Promise<string> {
  return (await import('../src/config.js')).config.taskQueue;
}

test('uses the shared task queue unless the deployment names another', async () => {
  expect(await taskQueue()).toBe('referrals');
  vi.resetModules();
  vi.stubEnv('TEMPORAL_TASK_QUEUE', 'referrals-pr-1');
  expect(await taskQueue()).toBe('referrals-pr-1');
});
