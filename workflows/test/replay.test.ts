import { readFile } from 'node:fs/promises';
import path from 'node:path';
import { Worker } from '@temporalio/worker';
import { test } from 'vitest';

// Recorded from a real run. If this fails, workflows that are already running would break on deploy:
// version the change instead of replacing the recording.
test('current workflow code can replay a recorded history', async () => {
  const file = path.join(__dirname, 'histories/import-report.json');
  const history = JSON.parse(await readFile(file, 'utf8'));
  await Worker.runReplayHistory(
    { workflowsPath: path.join(__dirname, '../src/workflows.ts') },
    history,
  );
}, 60_000);
