const { query } = require('../database');

async function check() {
  const r = await query("SELECT NOW() as pg_now, NOW() AT TIME ZONE 'UTC' as pg_utc");
  console.log('NODE JS UTC:', new Date().toISOString());
  console.log('PG RESULT:', r.rows[0]);
  process.exit(0);
}

check().catch(e => { console.error(e); process.exit(1); });
