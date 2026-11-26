const { query } = require('../database');

async function check() {
  const rideId = '0818bad0-febe-4585-b4a0-b33cc70ab38c';
  const ride = await query('SELECT * FROM rides WHERE id = $1', [rideId]);
  console.log('RIDE:', ride.rows);
  const offers = await query('SELECT * FROM ride_offers WHERE ride_id = $1', [rideId]);
  console.log('OFFERS:', offers.rows);
  const requests = await query('SELECT * FROM ride_requests WHERE ride_id = $1', [rideId]);
  console.log('REQUESTS:', requests.rows);
  process.exit(0);
}

check().catch(e => { console.error(e); process.exit(1); });
