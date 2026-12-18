export interface Referral {
  reportId: string;
  patientId: string;
  primarySite: string;
  documentKey: string;
}

export interface ReferralStore {
  /** Saves a referral and returns its record ID. Safe to repeat for the same report. */
  save(referral: Referral): Promise<string>;
}

/** The part of a Postgres client that the store needs. */
export interface Queryable {
  query(text: string, values: unknown[]): Promise<{ rows: unknown[] }>;
}

export function createReferralStore(db: Queryable): ReferralStore {
  return {
    async save({ reportId, patientId, primarySite, documentKey }) {
      // body_site replaces primary_site. Both are written until every version uses the new one.
      // One statement, so two attempts running at the same time cannot both insert.
      const { rows } = await db.query(
        `INSERT INTO referrals (report_id, patient_id, primary_site, body_site, document_key)
         VALUES ($1, $2, $3, $3, $4)
         ON CONFLICT (report_id) DO UPDATE
           SET patient_id = EXCLUDED.patient_id,
               primary_site = EXCLUDED.primary_site,
               body_site = EXCLUDED.body_site,
               document_key = EXCLUDED.document_key
         RETURNING record_id`,
        [reportId, patientId, primarySite, documentKey],
      );
      return (rows[0] as { record_id: string }).record_id;
    },
  };
}
