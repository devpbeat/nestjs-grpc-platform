import { createHash } from 'node:crypto';
import { ApplicationFailure, Context } from '@temporalio/activity';
import type { MappedReport, PatientMatch, Report } from './types';

// Stubs: each step returns a predictable value derived from its input. Later issues replace them.

/** Stores the original document and returns its key. */
export async function upload(report: Report): Promise<string> {
  return `reports/${report.reportId}.txt`;
}

/** Converts the report into the pipeline's own format. */
export async function map(report: Report, documentKey: string): Promise<MappedReport> {
  const { reportId, patient, primarySite } = report;
  return { reportId, documentKey, patient, primarySite: primarySite.toLowerCase() };
}

/** Checks the mapped data before anything is written. */
export async function validate(mapped: MappedReport): Promise<void> {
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
export async function matchPatient(mapped: MappedReport): Promise<PatientMatch> {
  failOnPurpose();
  const { familyName, givenName, birthDate } = mapped.patient;
  const key = [familyName, givenName, birthDate].join('|').toLowerCase();
  const digest = createHash('sha256').update(key).digest('hex').slice(0, 12);
  return { patientId: `patient-${digest}`, confidence: 1 };
}

/** Writes the result and returns the ID of the stored record. */
export async function commit(mapped: MappedReport, _patientId: string): Promise<string> {
  return `record-${mapped.reportId}`;
}

/** Checks that the stored record matches what was sent. */
export async function reconcile(_recordId: string): Promise<void> {}

/** Tells the patient navigator that a referral is ready. */
export async function notifyNavigator(_recordId: string): Promise<void> {}
