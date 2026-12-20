import { execFileSync, spawn } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { createConnection, createServer, type AddressInfo } from 'node:net';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { credentials, loadPackageDefinition, type ServiceError } from '@grpc/grpc-js';
import { loadSync } from '@grpc/proto-loader';
import { vi } from 'vitest';
import { PROTO_FILE, PROTO_ROOT } from '../src/app.js';
import type { Report, SubmitReportResponse } from '../src/generated/referrals/intake/v1/intake.js';

export async function freePort(): Promise<number> {
  const server = createServer();
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address() as AddressInfo;
  await new Promise((resolve) => server.close(resolve));
  return port;
}

export function load(file: string): any {
  return (loadPackageDefinition(loadSync(file, { includeDirs: [PROTO_ROOT] })) as any).referrals;
}

export function connect(url: string): any {
  return new (load(PROTO_FILE).intake.v1.IntakeService)(url, credentials.createInsecure());
}

/** Builds and starts the real Go service. */
export async function startRouter(
  url: string,
  environment: NodeJS.ProcessEnv = {},
): Promise<{ stop(): void }> {
  const workDir = mkdtempSync(path.join(tmpdir(), 'router-'));
  const binary = path.join(workDir, 'router');
  execFileSync('go', ['build', '-o', binary, '.'], { cwd: path.resolve('../router-go') });
  const child = spawn(binary, { env: { ...environment, ROUTER_ADDRESS: url }, stdio: 'ignore' });
  await vi.waitFor(
    () =>
      new Promise<void>((resolve, reject) => {
        const socket = createConnection({ host: '127.0.0.1', port: Number(url.split(':')[1]) });
        socket.once('connect', () => resolve(void socket.end())).once('error', reject);
      }),
    { timeout: 10_000 },
  );
  return {
    stop() {
      child.kill();
      rmSync(workDir, { recursive: true });
    },
  };
}

export function submit(
  target: any,
  request: unknown,
  deadline = Date.now() + 15_000,
): Promise<SubmitReportResponse> {
  return new Promise((resolve, reject) => {
    target.submitReport(request, { deadline }, (error: ServiceError | null, reply: SubmitReportResponse) =>
      error ? reject(error) : resolve(reply),
    );
  });
}

export const report = (reportId: string): Report => ({
  reportId,
  patient: { familyName: 'Example', givenName: 'Ada', birthDate: '1970-01-01' },
  primarySite: 'Breast',
  text: 'Synthetic report',
});
