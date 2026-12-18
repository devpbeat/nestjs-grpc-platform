import { proxyActivities } from '@temporalio/workflow';
import type * as activities from './activities';
import type { ImportResult, Report } from './types';

// Workflow code must be deterministic: Temporal replays it to rebuild its state. Anything that
// touches the network, the disk or the clock belongs in an activity.
const steps = proxyActivities<typeof activities>({ startToCloseTimeout: '10 seconds' });

export async function importReport(report: Report): Promise<ImportResult> {
  const documentKey = await steps.upload(report);
  const mapped = await steps.map(report, documentKey);
  await steps.validate(mapped);
  const match = await steps.matchPatient(mapped);
  const recordId = await steps.commit(mapped, match.patientId);
  await steps.reconcile(recordId);
  await steps.notifyNavigator(recordId);
  return { reportId: report.reportId, patientId: match.patientId, recordId };
}
