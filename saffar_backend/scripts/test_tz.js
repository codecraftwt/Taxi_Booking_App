const { query } = require('../database');
async function run() {
  const r = await query("SELECT NOW(), NOW() AT TIME ZONE 'UTC' as utc, NOW() AT TIME ZONE 'Asia/Kolkata' as ist");
  console.log('PG raw results:', r.rows[0]);
  const testInsert = await query(`INSERT INTO ride_offers (id, ride_id, driver_id, batch_number, search_ring, distance_km, eta_minutes, status, score, offered_at, expires_at, responded_at) VALUES ('test_t1', '0818bad0-febe-4585-b4a0-b33cc70ab38c', 'test_driver', 1, 'ring_1', 1, 1, 'TEST', 1, NOW(), NOW(), NOW() AT TIME ZONE 'UTC') RETURNING offered_at, expires_at, responded_at;`);
  console.log('Inserted test:', testInsert.rows[0]);
  await query("DELETE FROM ride_offers WHERE id = 'test_t1';");
  process.exit(0);
}
run().catch(e => { console.error(e); process.exit(1); });
