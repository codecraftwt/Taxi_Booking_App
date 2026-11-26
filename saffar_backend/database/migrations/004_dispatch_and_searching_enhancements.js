/**
 * Migration 004: Ride Dispatch, Sequential Search Radii, and Database Schema Enhancements
 */
async function up(client) {
  // 1. Update/insert matching settings in app_settings (3 KM, 5 KM, 8 KM, 15s window, 2 batch size)
  const settings = [
    { key: "matching.initial_radius_km", val: 3, desc: "Initial driver search radius in km (Round 1)", cat: "matching" },
    { key: "matching.second_radius_km", val: 5, desc: "Secondary driver search radius in km (Round 2)", cat: "matching" },
    { key: "matching.third_radius_km", val: 8, desc: "Tertiary driver search radius in km (Round 3)", cat: "matching" },
    { key: "matching.offer_expiry_seconds", val: 15, desc: "Driver offer acceptance window in seconds", cat: "matching" },
    { key: "matching.batch_1_size", val: 2, desc: "Batch 1 closest eligible drivers count", cat: "matching" },
    { key: "matching.batch_2_size", val: 3, desc: "Batch 2 closest eligible drivers count", cat: "matching" },
    { key: "matching.batch_3_size", val: 5, desc: "Batch 3 closest eligible drivers count", cat: "matching" },
  ];

  for (const s of settings) {
    await client.query(`
      INSERT INTO app_settings (key, value_json, description, category)
      VALUES ($1, $2, $3, $4)
      ON CONFLICT (key) DO UPDATE SET 
        value_json = EXCLUDED.value_json,
        description = EXCLUDED.description;
    `, [s.key, JSON.stringify(s.val), s.desc, s.cat]);
  }

  // 2. Add enhanced direct coordinate and fare columns to rides table
  await client.query(`
    ALTER TABLE rides ADD COLUMN IF NOT EXISTS pickup_latitude DOUBLE PRECISION;
    ALTER TABLE rides ADD COLUMN IF NOT EXISTS pickup_longitude DOUBLE PRECISION;
    ALTER TABLE rides ADD COLUMN IF NOT EXISTS pickup_address VARCHAR(1000);
    ALTER TABLE rides ADD COLUMN IF NOT EXISTS drop_latitude DOUBLE PRECISION;
    ALTER TABLE rides ADD COLUMN IF NOT EXISTS drop_longitude DOUBLE PRECISION;
    ALTER TABLE rides ADD COLUMN IF NOT EXISTS drop_address VARCHAR(1000);
    ALTER TABLE rides ADD COLUMN IF NOT EXISTS estimated_fare DOUBLE PRECISION;
    ALTER TABLE rides ADD COLUMN IF NOT EXISTS final_fare DOUBLE PRECISION;
    ALTER TABLE rides ADD COLUMN IF NOT EXISTS distance DOUBLE PRECISION;
    ALTER TABLE rides ADD COLUMN IF NOT EXISTS accepted_at TIMESTAMP WITH TIME ZONE;
    ALTER TABLE rides ADD COLUMN IF NOT EXISTS completed_at TIMESTAMP WITH TIME ZONE;

    -- Backfill direct fields from addresses if null
    UPDATE rides r
    SET 
      pickup_latitude = COALESCE(r.pickup_latitude, sa.lat),
      pickup_longitude = COALESCE(r.pickup_longitude, sa.lon),
      pickup_address = COALESCE(r.pickup_address, sa.street),
      drop_latitude = COALESCE(r.drop_latitude, da.lat),
      drop_longitude = COALESCE(r.drop_longitude, da.lon),
      drop_address = COALESCE(r.drop_address, da.street),
      estimated_fare = COALESCE(r.estimated_fare, r.price),
      final_fare = COALESCE(r.final_fare, r.price),
      completed_at = COALESCE(r.completed_at, r.end_time)
    FROM addresses sa, addresses da
    WHERE r.source_address_id = sa.id AND r.destination_address_id = da.id;
  `);

  // 3. Performance Indexes
  await client.query(`
    CREATE INDEX IF NOT EXISTS idx_rides_user_active_search 
    ON rides(user_id, status) 
    WHERE cancelled = false;

    CREATE INDEX IF NOT EXISTS idx_rides_driver_active_search 
    ON rides(driver_id, status) 
    WHERE cancelled = false;

    CREATE INDEX IF NOT EXISTS idx_rides_status ON rides(status);

    CREATE INDEX IF NOT EXISTS idx_ride_offers_composite 
    ON ride_offers(ride_id, driver_id, status, expires_at);
  `);
}

module.exports = { up };

