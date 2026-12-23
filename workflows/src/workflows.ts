import {
  ApplicationFailure,
  condition,
  defineQuery,
  defineSignal,
  patched,
  proxyActivities,
  setHandler,
  workflowInfo,
} from '@temporalio/workflow';
import type { Activities } from './activities';
import type { ImportResult, Progress, Report, Review } from './types';

// Workflow code must be deterministic: Temporal replays it to rebuild its state. Anything that
// touches the network, the disk or the clock belongs in an activity.
//
// startToCloseTimeout limits one attempt. scheduleToCloseTimeout limits all attempts together.

/** Local work on data we already have: if it keeps failing, waiting longer will not help. */
const { map, validate } = proxyActivities<Activities>({
  startToCloseTimeout: '5 seconds',
  retry: { initialInterval: '1 second', maximumAttempts: 3 },
});

/** Storage we own: expect short outages. */
const { upload, commit, reconcile } = proxyActivities<Activities>({
  startToCloseTimeout: '30 seconds',
  scheduleToCloseTimeout: '1 hour',
  retry: { initialInterval: '1 second', backoffCoefficient: 2, maximumInterval: '1 minute' },
});

/** The patient index belongs to another team: allow a long outage and back off further. */
const { matchPatient } = proxyActivities<Activities>({
  startToCloseTimeout: '10 seconds',
  scheduleToCloseTimeout: '1 day',
  retry: { initialInterval: '1 second', backoffCoefficient: 2, maximumInterval: '5 minutes' },
});

/** A late notification is worth little: stop after a few attempts. */
const { notifyNavigator, requestReview } = proxyActivities<Activities>({
  startToCloseTimeout: '10 seconds',
  retry: { initialInterval: '5 seconds', backoffCoefficient: 2, maximumAttempts: 5 },
});

const REVIEW_TIMEOUT = '3 days';

/**
 * Patches mark code added while workflows of an older version may still be running. See
 * docs/temporal/versioning.md for when each one can be removed.
 */
export const patches = {
  /** Added in #80: ask the navigator team for the review instead of waiting for someone to notice. */
  requestReview: 'request-review',
} as const;

/** Sent by a person to settle an uncertain match. */
export const reviewSignal = defineSignal<[Review]>('review');

/** Returns the current step and the state of the review. */
export const progressQuery = defineQuery<Progress>('progress');

export async function importReport(report: Report): Promise<ImportResult> {
  const { reportId } = report;
  const progress: Progress = { step: 'upload', review: 'not-needed' };
  setHandler(progressQuery, () => progress);
  setHandler(reviewSignal, ({ decision }) => {
    // Only the first valid decision counts, and only while the workflow is waiting for one.
    if (progress.review !== 'waiting') return;
    if (decision === 'approve') progress.review = 'approved';
    if (decision === 'reject') progress.review = 'rejected';
  });

  const documentKey = await upload(report);
  progress.step = 'map';
  const mapped = await map(report, documentKey);
  progress.step = 'validate';
  await validate(mapped);
  progress.step = 'match';
  const match = await matchPatient(mapped);

  if (match.needsReview) {
    progress.step = 'review';
    progress.review = 'waiting';
    // A workflow that reached this point before the patch existed has a timer here in its history,
    // not this activity. patched() is false while such a workflow replays, and true for all others.
    if (patched(patches.requestReview)) {
      await requestReview(reportId, report.navigatorTeam ?? 'general');
    }
    const decided = await condition(() => progress.review !== 'waiting', REVIEW_TIMEOUT);
    if (!decided) {
      progress.review = 'expired';
      // Fail instead of finishing quietly: a forgotten referral must be visible and can be resent.
      throw ApplicationFailure.nonRetryable(
        `Nobody reviewed the match within ${REVIEW_TIMEOUT}`,
        'ReviewTimeout',
      );
    }
    // The cast is needed because TypeScript cannot see that the signal handler changed the value.
    if ((progress.review as Progress['review']) === 'rejected') {
      progress.step = 'done';
      return { status: 'rejected', reportId };
    }
  }

  progress.step = 'commit';
  const recordId = await commit(
    mapped,
    match.patientId,
    // Set by the Temporal server, so a replay sees the same value.
    workflowInfo().startTime.toISOString(),
  );
  progress.step = 'reconcile';
  await reconcile(recordId);
  progress.step = 'notify';
  await notifyNavigator(recordId, report.navigatorTeam ?? 'general');
  progress.step = 'done';
  return { status: 'imported', reportId, patientId: match.patientId, recordId };
}
