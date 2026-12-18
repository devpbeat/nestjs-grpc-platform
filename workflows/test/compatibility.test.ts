import { readdir, readFile } from 'node:fs/promises';
import path from 'node:path';
import { PGlite } from '@electric-sql/pglite';
import { expect, test } from 'vitest';

// The statement of the version that is deployed now. During a rollout it runs against the new
// schema, and after a rollback too. Update it when a new version has replaced it everywhere.
const PREVIOUS_VERSION = `
  INSERT INTO referrals (report_id, patient_id, primary_site, body_site, document_key)
  VALUES ($1, $2, $3, $3, $4)
  ON CONFLICT (report_id) DO UPDATE
    SET patient_id = EXCLUDED.patient_id,
        primary_site = EXCLUDED.primary_site,
        body_site = EXCLUDED.body_site,
        document_key = EXCLUDED.document_key
  RETURNING record_id`;

test('the previous version still works with the new schema', async () => {
  const db = new PGlite();
  const folder = path.join(__dirname, '../../db/pipeline/migrations');
  const files = (await readdir(folder)).filter((name) => name.endsWith('.sql')).sort();
  for (const file of files) await db.exec(await readFile(path.join(folder, file), 'utf8'));

  const values = ['R-1', 'patient-1', 'breast', 'reports/R-1.txt'];
  const first = await db.query(PREVIOUS_VERSION, values);
  const second = await db.query(PREVIOUS_VERSION, values);
  expect(second.rows).toEqual(first.rows);
  await db.close();
}, 60_000);
