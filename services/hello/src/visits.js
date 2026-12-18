import pg from 'pg';

export function createVisits(connectionString) {
  if (!connectionString) throw new Error('DATABASE_URL is required');
  const pool = new pg.Pool({
    connectionString,
    max: 5,
    connectionTimeoutMillis: 3000,
    query_timeout: 3000,
  });
  // Without this listener, losing an idle connection would crash the process.
  pool.on('error', (error) => console.error('idle connection lost:', error.message));

  return {
    async record() {
      await pool.query('INSERT INTO visits DEFAULT VALUES');
    },
    async count() {
      const { rows } = await pool.query('SELECT count(*)::int AS total FROM visits');
      return rows[0].total;
    },
    close: () => pool.end(),
  };
}
