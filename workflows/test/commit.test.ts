import { readdir, readFile } from 'node:fs/promises';
import path from 'node:path';
import { PGlite } from '@electric-sql/pglite';
import { afterAll, beforeAll, expect, test } from 'vitest';
import { createReferralStore, type ReferralStore } from '../src/referral-store';

// PGlite is Postgres compiled to run inside Node.js, so these tests run the real SQL.
let db: PGlite;
let store: ReferralStore;

beforeAll(async () => {
  db = new PGlite();
  // The real migrations, in the order Atlas applies them.
  const folder = path.join(__dirname, '../../db/pipeline/migrations');
  const files = (await readdir(folder)).filter((name) => name.endsWith('.sql')).sort();
  for (const file of files) await db.exec(await readFile(path.join(folder, file), 'utf8'));
  store = createReferralStore(db);
}, 60_000);

afterAll(() => db?.close());

const referral = {
  reportId: 'R-1',
  patientId: 'patient-1',
  primarySite: 'breast',
  documentKey: 'reports/R-1.txt',
};
const rowsFor = async (reportId: string) =>
  (await db.query('SELECT * FROM referrals WHERE report_id = $1', [reportId])).rows;

test('saving the same report twice leaves one identical row', async () => {
  const first = await store.save(referral);
  const before = await rowsFor('R-1');
  const second = await store.save(referral);

  expect(second).toBe(first);
  expect(before).toHaveLength(1);
  expect(await rowsFor('R-1')).toEqual(before);
});

test('writes the body site to the old and the new column', async () => {
  await store.save({ ...referral, reportId: 'R-3' });
  await store.save({ ...referral, reportId: 'R-3', primarySite: 'lung' });
  expect(await rowsFor('R-3')).toMatchObject([{ primary_site: 'lung', body_site: 'lung' }]);
});

test('saving corrected data updates the row and keeps its record ID', async () => {
  const first = await store.save({ ...referral, reportId: 'R-2' });
  const second = await store.save({ ...referral, reportId: 'R-2', patientId: 'patient-2' });

  expect(second).toBe(first);
  expect(await rowsFor('R-2')).toMatchObject([{ patient_id: 'patient-2', record_id: first }]);
});
