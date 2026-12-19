export interface Referral {
  reportId: string;
  patientId: string;
  primarySite: string;
  documentKey: string;
  /** When the pipeline accepted the report. Absent in steps scheduled before it was recorded. */
  receivedAt?: string;
}

export interface ReferralStore {
  /** Saves a referral and returns its record ID. Safe to repeat for the same report. */
  save(referral: Referral): Promise<string>;
  /** Records when the navigator was told. Repeating it keeps the first time. */
  markNotified(recordId: string): Promise<void>;
}

/** The part of a Postgres client that the store needs. */
export interface Queryable {
  query(text: string, values: unknown[]): Promise<{ rows: unknown[] }>;
}

export function createReferralStore(db: Queryable): ReferralStore {
  return {
    async save({ reportId, patientId, primarySite, documentKey, receivedAt }) {
      // One statement, so two attempts running at the same time cannot both insert.
      // An update leaves received_at alone: a report sent again was still received the first time.
      const { rows } = await db.query(
        `INSERT INTO referrals (report_id, patient_id, body_site, document_key, received_at)
         VALUES ($1, $2, $3, $4, $5)
         ON CONFLICT (report_id) DO UPDATE
           SET patient_id = EXCLUDED.patient_id,
               body_site = EXCLUDED.body_site,
               document_key = EXCLUDED.document_key
         RETURNING record_id`,
        [reportId, patientId, primarySite, documentKey, receivedAt ?? null],
      );
      return (rows[0] as { record_id: string }).record_id;
    },
    async markNotified(recordId) {
      await db.query(
        'UPDATE referrals SET notified_at = now() WHERE record_id = $1 AND notified_at IS NULL',
        [recordId],
      );
    },
  };
}
