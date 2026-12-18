import { proxyActivities } from '@temporalio/workflow';
import type * as activities from './activities';
import type { ImportResult, Report } from './types';

// Workflow code must be deterministic: Temporal replays it to rebuild its state. Anything that
// touches the network, the disk or the clock belongs in an activity.
//
// startToCloseTimeout limits one attempt. scheduleToCloseTimeout limits all attempts together.

/** Local work on data we already have: if it keeps failing, waiting longer will not help. */
const { map, validate } = proxyActivities<typeof activities>({
  startToCloseTimeout: '5 seconds',
  retry: { initialInterval: '1 second', maximumAttempts: 3 },
});

/** Storage we own: expect short outages. */
const { upload, commit, reconcile } = proxyActivities<typeof activities>({
  startToCloseTimeout: '30 seconds',
  scheduleToCloseTimeout: '1 hour',
  retry: { initialInterval: '1 second', backoffCoefficient: 2, maximumInterval: '1 minute' },
});

/** The patient index belongs to another team: allow a long outage and back off further. */
const { matchPatient } = proxyActivities<typeof activities>({
  startToCloseTimeout: '10 seconds',
  scheduleToCloseTimeout: '1 day',
  retry: { initialInterval: '1 second', backoffCoefficient: 2, maximumInterval: '5 minutes' },
});

/** A late notification is worth little: stop after a few attempts. */
const { notifyNavigator } = proxyActivities<typeof activities>({
  startToCloseTimeout: '10 seconds',
  retry: { initialInterval: '5 seconds', backoffCoefficient: 2, maximumAttempts: 5 },
});

export async function importReport(report: Report): Promise<ImportResult> {
  const documentKey = await upload(report);
  const mapped = await map(report, documentKey);
  await validate(mapped);
  const match = await matchPatient(mapped);
  const recordId = await commit(mapped, match.patientId);
  await reconcile(recordId);
  await notifyNavigator(recordId);
  return { reportId: report.reportId, patientId: match.patientId, recordId };
}
