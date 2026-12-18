export const TASK_QUEUE = 'referrals';

/** A pathology report as it arrives. All data in this project is synthetic. */
export interface Report {
  reportId: string;
  patient: { familyName: string; givenName: string; birthDate: string };
  primarySite: string;
  text: string;
  /** Chosen by the router service. Absent when the report was submitted without it. */
  navigatorTeam?: string;
}

export interface MappedReport {
  reportId: string;
  documentKey: string;
  patient: Report['patient'];
  primarySite: string;
}

export interface PatientMatch {
  patientId: string;
  /** From 0 (no match) to 1 (certain). */
  confidence: number;
  /** True when a person has to confirm the match. */
  needsReview: boolean;
}

export type ImportResult =
  | { status: 'imported'; reportId: string; patientId: string; recordId: string }
  | { status: 'rejected'; reportId: string };

export interface Review {
  decision: 'approve' | 'reject';
  reviewer: string;
}

export interface Progress {
  step:
    | 'upload'
    | 'map'
    | 'validate'
    | 'match'
    | 'review'
    | 'commit'
    | 'reconcile'
    | 'notify'
    | 'done';
  review: 'not-needed' | 'waiting' | 'approved' | 'rejected' | 'expired';
}
