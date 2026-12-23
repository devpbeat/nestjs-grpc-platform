import { createHash } from 'node:crypto';
import { ApplicationFailure, Context } from '@temporalio/activity';
import type { ReferralStore } from './referral-store';
import type { MappedReport, PatientMatch, Report } from './types';

// All steps except commit are stubs: they return a predictable value derived from their input.

/** Stores the original document and returns its key. */
async function upload(report: Report): Promise<string> {
  return `reports/${report.reportId}.txt`;
}

/** Converts the report into the pipeline's own format. */
async function map(report: Report, documentKey: string): Promise<MappedReport> {
  const { reportId, patient, primarySite } = report;
  return { reportId, documentKey, patient, primarySite: primarySite.toLowerCase() };
}

/** Checks the mapped data before anything is written. */
async function validate(mapped: MappedReport): Promise<void> {
  if (!mapped.primarySite.trim()) {
    // Trying again cannot fix bad input, so fail at once.
    throw ApplicationFailure.nonRetryable('primarySite is required', 'ValidationError');
  }
}

/** Demo switch: MATCH_FAILURES=N makes the first N attempts of every match fail. */
function failOnPurpose(): void {
  const failures = Number(process.env.MATCH_FAILURES ?? 0);
  const { attempt } = Context.current().info;
  if (attempt <= failures) {
    throw new Error(`Patient index unavailable (injected failure ${attempt} of ${failures})`);
  }
}

/** Finds the patient this report belongs to. */
async function matchPatient(mapped: MappedReport): Promise<PatientMatch> {
  failOnPurpose();
  const { familyName, givenName, birthDate } = mapped.patient;
  const key = [familyName, givenName, birthDate].join('|').toLowerCase();
  const digest = createHash('sha256').update(key).digest('hex').slice(0, 12);
  // Stub rule: without a birth date, two people with the same name look identical.
  const confidence = birthDate ? 1 : 0.5;
  // Decided here, not in the workflow: workflow code must not read settings that can change.
  const threshold = Number(process.env.MATCH_REVIEW_THRESHOLD ?? 0.8);
  return { patientId: `patient-${digest}`, confidence, needsReview: confidence < threshold };
}

/** Asks the navigator team to confirm an uncertain match. */
async function requestReview(_reportId: string, _team: string): Promise<void> {}

/** Checks that the stored record matches what was sent. */
async function reconcile(_recordId: string): Promise<void> {}

/** Connects the steps to the systems they need. */
export function createActivities(store: ReferralStore) {
  return {
    upload,
    map,
    validate,
    matchPatient,
    requestReview,
    /** Writes the result and returns the ID of the stored record. */
    commit: (
      { reportId, primarySite, documentKey }: MappedReport,
      patientId: string,
      receivedAt?: string,
    ) => store.save({ reportId, patientId, primarySite, documentKey, receivedAt }),
    reconcile,
    /** Tells the navigator team that a referral is ready, then records when that happened. */
    async notifyNavigator(recordId: string, _team: string): Promise<void> {
      await store.markNotified(recordId);
    },
  };
}

export type Activities = ReturnType<typeof createActivities>;
