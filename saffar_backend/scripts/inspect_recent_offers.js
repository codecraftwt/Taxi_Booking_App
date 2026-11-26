const { query } = require('../database');
async function run() {
  const r = await query("SELECT id, ride_id, driver_id, status, offered_at, expires_at, responded_at FROM ride_offers ORDER BY offered_at DESC LIMIT 5");
  console.log('recent offers:', r.rows);
  process.exit(0);
}
run().catch(console.error);
