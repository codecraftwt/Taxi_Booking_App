/**
 * Migration 005: Complete Ride Lifecycle, Detailed Fare Breakdown, Pricing Snapshot & Receipt Enhancements
 */
async function up(client) {
  // 1. Extend rides table with granular fare breakdown components, timestamps, and pricing snapshot
  await client.query(`
    ALTER TABLE rides ADD COLUMN IF NOT EXISTS duration_minutes INT DEFAULT 0;
    ALTER TABLE rides ADD COLUMN IF NOT EXISTS actual_distance_km DOUBLE PRECISION;
    ALTER TABLE rides ADD COLUMN IF NOT EXISTS base_fare DOUBLE PRECISION DEFAULT 0.0;
    ALTER TABLE rides ADD COLUMN IF NOT EXISTS distance_fare DOUBLE PRECISION DEFAULT 0.0;
    ALTER TABLE rides ADD COLUMN IF NOT EXISTS time_fare DOUBLE PRECISION DEFAULT 0.0;
    ALTER TABLE rides ADD COLUMN IF NOT EXISTS waiting_charges DOUBLE PRECISION DEFAULT 0.0;
    ALTER TABLE rides ADD COLUMN IF NOT EXISTS additional_charges DOUBLE PRECISION DEFAULT 0.0;
    ALTER TABLE rides ADD COLUMN IF NOT EXISTS surge_amount DOUBLE PRECISION DEFAULT 0.0;
    ALTER TABLE rides ADD COLUMN IF NOT EXISTS discount_amount DOUBLE PRECISION DEFAULT 0.0;
    ALTER TABLE rides ADD COLUMN IF NOT EXISTS tax_amount DOUBLE PRECISION DEFAULT 0.0;
    ALTER TABLE rides ADD COLUMN IF NOT EXISTS platform_commission DOUBLE PRECISION DEFAULT 0.0;
    ALTER TABLE rides ADD COLUMN IF NOT EXISTS driver_earnings DOUBLE PRECISION DEFAULT 0.0;
    ALTER TABLE rides ADD COLUMN IF NOT EXISTS otp_verified_at TIMESTAMP WITH TIME ZONE;
    ALTER TABLE rides ADD COLUMN IF NOT EXISTS pricing_snapshot JSONB;

    -- Backfill default values from existing columns if available
    UPDATE rides 
    SET 
      actual_distance_km = COALESCE(actual_distance_km, distance, 0.0),
      driver_earnings = COALESCE(driver_earnings, (SELECT net_earnings FROM driver_earnings de WHERE de.ride_id = rides.id LIMIT 1)),
      platform_commission = COALESCE(platform_commission, (SELECT commission_amount FROM driver_earnings de WHERE de.ride_id = rides.id LIMIT 1));
  `);

  // 2. Extend fare_breakdowns table with waiting_charges, additional_charges, and pricing_snapshot
  await client.query(`
    ALTER TABLE fare_breakdowns ADD COLUMN IF NOT EXISTS waiting_charges_minor INT DEFAULT 0;
    ALTER TABLE fare_breakdowns ADD COLUMN IF NOT EXISTS additional_charges_minor INT DEFAULT 0;
    ALTER TABLE fare_breakdowns ADD COLUMN IF NOT EXISTS pricing_snapshot JSONB;
  `);

  // 3. Ensure ride_status_history has proper indexes
  await client.query(`
    CREATE INDEX IF NOT EXISTS idx_ride_status_history_ride_created 
    ON ride_status_history(ride_id, created_at DESC);
  `);

  // 4. Ensure settings include OTP validity duration and max attempts
  await client.query(`
    INSERT INTO app_settings (key, value_json, description, category)
    VALUES 
      ('otp.expiry_minutes', '15', 'Validity duration for ride-start OTP in minutes', 'security'),
      ('otp.max_attempts', '5', 'Maximum incorrect OTP attempts before locking', 'security')
    ON CONFLICT (key) DO NOTHING;
  `);
}

module.exports = { up };
