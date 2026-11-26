const { query } = require('../database');

async function inspectOffers() {
  const rideId = '0818bad0-febe-4585-b4a0-b33cc70ab38c';
  const r = await query('SELECT * FROM ride_offers WHERE ride_id = $1', [rideId]);
  console.log('OFFERS:', r.rows);
  const reqs = await query('SELECT * FROM ride_requests WHERE ride_id = $1', [rideId]);
  console.log('REQUESTS:', reqs.rows);
  process.exit(0);
}

inspectOffers().catch(e => { console.error(e); process.exit(1); });
