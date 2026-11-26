/**
 * Migration 006: 100% Subscription-Based Platform Architecture
 * 
 * - Creates subscription_plans with integer paise pricing and configurable duration
 * - Creates driver_subscriptions tracking full lifecycle: pending_payment -> pending_approval -> active -> expired/rejected
 * - Creates subscription_payments audit log for Razorpay orders and webhook verifications
 * - Extends drivers table with subscription_status, active_subscription_id, subscription_end_date
 * - Zeros out platform commission in active app_settings and fare_configs
 */

async function up(client) {
  // 1. Subscription Plans Table
  await client.query(`
    CREATE TABLE IF NOT EXISTS subscription_plans (
      id VARCHAR(64) PRIMARY KEY,
      name VARCHAR(100) NOT NULL,
      duration_days INT NOT NULL,
      price_minor INT NOT NULL, -- Stored in paise (e.g. 49900 = ₹499.00)
      currency VARCHAR(10) DEFAULT 'INR',
      description TEXT,
      features JSONB DEFAULT '[]'::jsonb,
      is_active BOOLEAN DEFAULT true,
      created_at TIMESTAMP WITH TIME ZONE DEFAULT (NOW() AT TIME ZONE 'UTC'),
      updated_at TIMESTAMP WITH TIME ZONE DEFAULT (NOW() AT TIME ZONE 'UTC')
    );
    CREATE INDEX IF NOT EXISTS idx_subscription_plans_active ON subscription_plans(is_active);
  `);

  // Seed default subscription plans (Monthly, Quarterly, Yearly)
  const defaultPlans = [
    {
      id: "sub_plan_monthly",
      name: "Monthly Plan",
      duration_days: 30,
      price_minor: 49900, // ₹499
      description: "Standard 30-day driver partner subscription with zero platform commission.",
      features: JSON.stringify([
        "0% per-ride commission (keep 100% fare)",
        "Valid for 30 full days",
        "Unlimited ride requests & acceptances",
        "Standard driver support"
      ]),
    },
    {
      id: "sub_plan_quarterly",
      name: "Quarterly Plan",
      duration_days: 90,
      price_minor: 129900, // ₹1,299
      description: "Popular 90-day driver partner subscription. Save over monthly renewal.",
      features: JSON.stringify([
        "0% per-ride commission (keep 100% fare)",
        "Valid for 90 days (save ₹198)",
        "Unlimited ride requests & acceptances",
        "Priority driver support"
      ]),
    },
    {
      id: "sub_plan_yearly",
      name: "Annual Plan",
      duration_days: 365,
      price_minor: 449900, // ₹4,499
      description: "Full-year premium driver partner subscription with maximum savings.",
      features: JSON.stringify([
        "0% per-ride commission (keep 100% fare)",
        "Valid for 365 days (maximum value)",
        "Unlimited ride requests & acceptances",
        "VIP driver badge & priority dispatch"
      ]),
    },
  ];

  for (const p of defaultPlans) {
    await client.query(
      `INSERT INTO subscription_plans (id, name, duration_days, price_minor, description, features, is_active)
       VALUES ($1, $2, $3, $4, $5, $6, true)
       ON CONFLICT (id) DO UPDATE SET
         name = EXCLUDED.name,
         duration_days = EXCLUDED.duration_days,
         price_minor = EXCLUDED.price_minor,
         description = EXCLUDED.description,
         features = EXCLUDED.features;`,
      [p.id, p.name, p.duration_days, p.price_minor, p.description, p.features]
    );
  }

  // 2. Driver Subscriptions Table
  await client.query(`
    CREATE TABLE IF NOT EXISTS driver_subscriptions (
      id VARCHAR(64) PRIMARY KEY,
      driver_id VARCHAR(64) NOT NULL REFERENCES drivers(id) ON DELETE CASCADE,
      plan_id VARCHAR(64) NOT NULL REFERENCES subscription_plans(id),
      plan_name VARCHAR(100) NOT NULL,
      duration_days INT NOT NULL,
      price_minor INT NOT NULL,
      currency VARCHAR(10) DEFAULT 'INR',
      status VARCHAR(32) NOT NULL DEFAULT 'pending_payment', 
      -- Lifecycle: 'pending_payment', 'pending_approval', 'active', 'expired', 'rejected', 'cancelled'
      payment_status VARCHAR(32) NOT NULL DEFAULT 'created',
      -- Payment: 'created', 'captured', 'failed', 'refunded'
      razorpay_order_id VARCHAR(100),
      razorpay_payment_id VARCHAR(100),
      razorpay_signature VARCHAR(255),
      start_date TIMESTAMP WITH TIME ZONE,
      end_date TIMESTAMP WITH TIME ZONE,
      approved_by VARCHAR(64) REFERENCES admin_users(id) ON DELETE SET NULL,
      approved_at TIMESTAMP WITH TIME ZONE,
      rejection_reason TEXT,
      created_at TIMESTAMP WITH TIME ZONE DEFAULT (NOW() AT TIME ZONE 'UTC'),
      updated_at TIMESTAMP WITH TIME ZONE DEFAULT (NOW() AT TIME ZONE 'UTC')
    );

    CREATE INDEX IF NOT EXISTS idx_driver_subscriptions_driver_id ON driver_subscriptions(driver_id);
    CREATE INDEX IF NOT EXISTS idx_driver_subscriptions_status ON driver_subscriptions(status);
    CREATE INDEX IF NOT EXISTS idx_driver_subscriptions_order ON driver_subscriptions(razorpay_order_id);
    CREATE INDEX IF NOT EXISTS idx_driver_subscriptions_end_date ON driver_subscriptions(end_date);
  `);

  // 3. Subscription Payments Audit Table
  await client.query(`
    CREATE TABLE IF NOT EXISTS subscription_payments (
      id VARCHAR(64) PRIMARY KEY,
      subscription_id VARCHAR(64) NOT NULL REFERENCES driver_subscriptions(id) ON DELETE CASCADE,
      driver_id VARCHAR(64) NOT NULL REFERENCES drivers(id) ON DELETE CASCADE,
      amount_minor INT NOT NULL,
      currency VARCHAR(10) DEFAULT 'INR',
      gateway VARCHAR(50) DEFAULT 'RAZORPAY',
      gateway_order_id VARCHAR(100),
      gateway_payment_id VARCHAR(100),
      gateway_signature VARCHAR(255),
      status VARCHAR(32) NOT NULL, -- 'PENDING', 'CAPTURED', 'FAILED', 'REFUNDED'
      idempotency_key VARCHAR(128) UNIQUE,
      raw_response JSONB,
      created_at TIMESTAMP WITH TIME ZONE DEFAULT (NOW() AT TIME ZONE 'UTC')
    );

    CREATE INDEX IF NOT EXISTS idx_subscription_payments_sub ON subscription_payments(subscription_id);
    CREATE INDEX IF NOT EXISTS idx_subscription_payments_driver ON subscription_payments(driver_id);
    CREATE INDEX IF NOT EXISTS idx_subscription_payments_order ON subscription_payments(gateway_order_id);
  `);

  // 4. Extend Drivers Table with Subscription Status & Pointers
  await client.query(`
    ALTER TABLE drivers ADD COLUMN IF NOT EXISTS subscription_status VARCHAR(32) DEFAULT 'pending_payment';
    ALTER TABLE drivers ADD COLUMN IF NOT EXISTS active_subscription_id VARCHAR(64);
    ALTER TABLE drivers ADD COLUMN IF NOT EXISTS subscription_end_date TIMESTAMP WITH TIME ZONE;

    CREATE INDEX IF NOT EXISTS idx_drivers_subscription_status ON drivers(subscription_status);

    -- Safe transition: Ensure existing drivers are marked as requiring subscription to go online
    UPDATE drivers 
    SET subscription_status = 'pending_payment'
    WHERE subscription_status IS NULL;
  `);

  // 5. Zero-out active commission settings in database
  await client.query(`
    UPDATE app_settings 
    SET value_json = '0.0'::jsonb 
    WHERE key = 'pricing.commission_rate';

    UPDATE fare_configs 
    SET commission_percentage = 0.0;
  `);
}

module.exports = { up };
