import { readdir, readFile } from 'node:fs/promises';
import path from 'node:path';
import { PGlite } from '@electric-sql/pglite';
import { expect, test } from 'vitest';

test('a row written before body_site existed gets its value', async () => {
  const db = new PGlite();
  const folder = path.join(__dirname, '../../db/pipeline/migrations');
  const files = (await readdir(folder)).filter((name) => name.endsWith('.sql')).sort();
  for (const file of files) {
    if (file.startsWith('20261218110000')) {
      await db.exec(`INSERT INTO referrals (report_id, patient_id, primary_site, document_key)
                     VALUES ('R-old', 'patient-1', 'breast', 'reports/R-old.txt')`);
    }
    await db.exec(await readFile(path.join(folder, file), 'utf8'));
  }
  const { rows } = await db.query('SELECT body_site FROM referrals');
  expect(rows).toEqual([{ body_site: 'breast' }]);
  await db.close();
}, 60_000);
