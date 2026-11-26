const { query } = require('../database');

async function check() {
  const rides = await query('SELECT id, status, driver_id, created_at, accepted_at FROM rides ORDER BY created_at DESC LIMIT 5');
  console.log(rides.rows);
  process.exit(0);
}

check().catch(e => { console.error(e); process.exit(1); });
