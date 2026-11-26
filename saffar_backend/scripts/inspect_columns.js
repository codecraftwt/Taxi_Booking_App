const { query } = require('../database');

async function check() {
  const r = await query("SELECT column_name, data_type FROM information_schema.columns WHERE table_name = 'ride_offers'");
  console.log('ride_offers columns:', r.rows);
  const r2 = await query("SELECT column_name, data_type FROM information_schema.columns WHERE table_name = 'ride_requests'");
  console.log('ride_requests columns:', r2.rows);
  const r3 = await query("SELECT column_name, data_type FROM information_schema.columns WHERE table_name = 'rides'");
  console.log('rides columns:', r3.rows.filter(c => c.column_name.includes('time') || c.column_name.includes('at')));
  process.exit(0);
}

check().catch(e => { console.error(e); process.exit(1); });
