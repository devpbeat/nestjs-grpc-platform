import { readdir, readFile } from 'node:fs/promises';
import path from 'node:path';
import { PGlite } from '@electric-sql/pglite';
import { afterEach, beforeEach, expect, test } from 'vitest';
import { createReferralStore, type ReferralStore } from '../src/referral-store';

let db: PGlite;
let store: ReferralStore;

beforeEach(async () => {
  db = new PGlite();
  const folder = path.join(__dirname, '../../db/pipeline/migrations');
  const files = (await readdir(folder)).filter((name) => name.endsWith('.sql')).sort();
  for (const file of files) await db.exec(await readFile(path.join(folder, file), 'utf8'));
  store = createReferralStore(db);
}, 60_000);

afterEach(() => db.close());

const RECEIVED = '2026-01-01T00:00:00.000Z';

/** Stores five reports, the smallest group that is shown by name. */
async function load(primarySite: string, receivedAt?: string): Promise<string[]> {
  const ids: string[] = [];
  for (let n = 1; n <= 5; n += 1) {
    const reportId = `${primarySite}-${n}`;
    ids.push(
      await store.save({ reportId, patientId: 'p', primarySite, documentKey: 'd', receivedAt }),
    );
  }
  return ids;
}
const notifyAfter = (id: string, seconds: number) =>
  db.query(
    `UPDATE referrals SET notified_at = received_at + $2 * interval '1 second' WHERE record_id = $1`,
    [id, seconds],
  );
const report = async () =>
  (await db.query('SELECT * FROM analytics_by_body_site ORDER BY body_site NULLS LAST')).rows;

test('reports volume and time to navigation for each site and in total', async () => {
  const breast = await load('breast', RECEIVED);
  const lung = await load('lung', RECEIVED);
  for (const [index, id] of breast.entries()) await notifyAfter(id, index + 1);
  for (const id of lung) await notifyAfter(id, 60);

  expect(await report()).toMatchObject([
    { body_site: 'breast', referrals: 5, notified: 5, median_seconds: 3, p90_seconds: 4.6 },
    { body_site: 'lung', referrals: 5, notified: 5, median_seconds: 60 },
    // Half of all ten took less than 32.5 seconds. The average of both medians would be 31.5.
    { body_site: null, referrals: 10, notified: 10, median_seconds: 32.5 },
  ]);
});

test('loading the same reports again changes nothing', async () => {
  for (const id of await load('breast', RECEIVED)) await store.markNotified(id);
  const before = await report();

  // Sent again a day later, as after a failed workflow.
  for (const id of await load('breast', '2026-01-02T00:00:00.000Z')) await store.markNotified(id);

  expect(before).toMatchObject([{ referrals: 5, notified: 5 }, { referrals: 5 }]);
  expect(await report()).toEqual(before);
});

test('counts a report without a known time, but does not guess the time', async () => {
  await load('breast');
  const [id] = await load('lung', RECEIVED);
  await notifyAfter(id!, 10);
  // A row from before the change stays unknown, even when its report is processed again.
  for (const old of await load('breast', RECEIVED)) await store.markNotified(old);

  expect(await report()).toMatchObject([
    { body_site: 'breast', referrals: 5, notified: 0, time_unknown: 5, median_seconds: null },
    { body_site: 'lung', referrals: 5, notified: 1, waiting: 4, median_seconds: 10 },
    { body_site: null, referrals: 10, time_unknown: 5, waiting: 4, median_seconds: 10 },
  ]);
});

test('hides groups that are small enough to show single reports', async () => {
  await load('breast', RECEIVED);
  await store.save({ reportId: 'R', patientId: 'p', primarySite: 'rare', documentKey: 'd' });

  expect((await report()).map((row) => (row as { body_site: string }).body_site)).toEqual([
    'breast',
    'other',
    null,
  ]);
});
