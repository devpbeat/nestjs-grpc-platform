import type { Report, SubmitReportRequest } from './generated/referrals/intake/v1/intake.js';

/** Temporal refuses inputs over 2 MB, so stop well below that with a clear message. */
const MAX_TEXT_BYTES = 1_000_000;

/** The report as the workflow expects it, with every required field present. */
export type ValidReport = Report & { patient: NonNullable<Report['patient']> };

export class InvalidReport extends Error {}

function isCalendarDate(value: string): boolean {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
  const date = new Date(`${value}T00:00:00Z`);
  // JavaScript turns 31 February into 3 March, so compare with the original text.
  return !Number.isNaN(date.getTime()) && date.toISOString().startsWith(value);
}

/** Checks what Protobuf cannot express. Messages never repeat the received values. */
export function validate({ report }: SubmitReportRequest): ValidReport {
  if (!report) throw new InvalidReport('report is required');
  const { reportId, patient, primarySite, text } = report;

  if (!/^[A-Za-z0-9._-]{1,100}$/.test(reportId)) {
    throw new InvalidReport('report_id must have 1 to 100 letters, digits, dots, dashes or underscores');
  }
  if (!patient) throw new InvalidReport('patient is required');
  if (!patient.familyName.trim()) throw new InvalidReport('patient.family_name is required');
  if (!patient.givenName.trim()) throw new InvalidReport('patient.given_name is required');
  if (patient.birthDate && !isCalendarDate(patient.birthDate)) {
    throw new InvalidReport('patient.birth_date must be a valid date as YYYY-MM-DD, or empty');
  }
  if (!primarySite.trim()) throw new InvalidReport('primary_site is required');
  if (Buffer.byteLength(text) > MAX_TEXT_BYTES) {
    throw new InvalidReport(`text must not exceed ${MAX_TEXT_BYTES} bytes`);
  }
  return { ...report, patient };
}
