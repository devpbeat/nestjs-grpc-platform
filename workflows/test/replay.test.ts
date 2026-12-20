import { readFile } from 'node:fs/promises';
import path from 'node:path';
import { Worker } from '@temporalio/worker';
import { test } from 'vitest';
import { workflowTracingModules } from '../src/worker-tracing';

// Recorded from a real run. If this fails, workflows that are already running would break on deploy:
// version the change instead of replacing the recording.
test.each([
  ['without tracing', []],
  ['with tracing', workflowTracingModules],
])('current workflow code can replay a recorded history %s', async (_name, workflowModules) => {
  const file = path.join(__dirname, 'histories/import-report.json');
  const history = JSON.parse(await readFile(file, 'utf8'));
  await Worker.runReplayHistory(
    {
      workflowsPath: path.join(__dirname, '../src/workflows.ts'),
      interceptors: { workflowModules },
    },
    history,
  );
}, 60_000);
