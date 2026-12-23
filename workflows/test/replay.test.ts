import { readFile } from 'node:fs/promises';
import path from 'node:path';
import { Worker } from '@temporalio/worker';
import { test } from 'vitest';
import { workflowTracingModules } from '../src/worker-tracing';

// Recorded from real runs with older versions of the workflow code. If one fails, workflows that are
// already running would break on deploy: version the change with patched() instead of replacing the
// recording. See docs/temporal/versioning.md.
const histories = [
  // A report that went through every step.
  'import-report.json',
  // Stopped while waiting up to three days for a person to review the match: the kind of workflow
  // that is still running when the next version is deployed.
  'import-report-waiting-for-review.json',
];
const interceptors = [
  ['without tracing', []],
  ['with tracing', workflowTracingModules],
] as const;

test.each(histories.flatMap((file) => interceptors.map(([name, modules]) => [file, name, modules])))(
  'current workflow code can replay %s %s',
  async (file, _name, workflowModules) => {
    const history = JSON.parse(await readFile(path.join(__dirname, 'histories', file as string), 'utf8'));
    await Worker.runReplayHistory(
      {
        workflowsPath: path.join(__dirname, '../src/workflows.ts'),
        interceptors: { workflowModules: workflowModules as string[] },
      },
      history,
    );
  },
  60_000,
);
