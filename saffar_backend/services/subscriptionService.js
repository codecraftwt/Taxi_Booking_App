const crypto = require("crypto");
const { v4: uuidv4 } = require("uuid");
const { pool, query } = require("../database");
const razorpayConfig = require("../config/razorpay");

/**
 * Validates Razorpay payment signature using HMAC SHA-256
 */
function verifyRazorpaySignature({ orderId, paymentId, signature }) {
  return razorpayConfig.verifyPaymentSignature({ orderId, paymentId, signature });
}

/**
 * Validates Razorpay Webhook signature using HMAC SHA-256
 */
function verifyRazorpayWebhookSignature(rawBody, signature) {
  return razorpayConfig.verifyWebhookSignature(rawBody, signature);
}

/**
 * Fetches all active subscription plans from database
 */
async function getActivePlans() {
  const res = await query(
    `SELECT id, name, duration_days, price_minor, currency, description, features, is_active
     FROM subscription_plans
     WHERE is_active = true
     ORDER BY price_minor ASC`
  );
  return res.rows.map((row) => {
    const priceInr = (row.price_minor || 0) / 100.0;
    return {
      id: row.id,
      name: row.name,
      duration_days: row.duration_days,
      price_minor: row.price_minor,
      price_inr: priceInr,
      price: priceInr,
      currency: row.currency || "INR",
      description: row.description,
      features: Array.isArray(row.features) ? row.features : JSON.parse(row.features || "[]"),
    };
  });
}

/**
 * Fetches a single subscription plan by ID
 */
async function getPlanById(planId) {
  const res = await query(
    `SELECT id, name, duration_days, price_minor, currency, description, features, is_active
     FROM subscription_plans
     WHERE id = $1`,
    [planId]
  );
  if (res.rows.length === 0) return null;
  const row = res.rows[0];
  const priceInr = (row.price_minor || 0) / 100.0;
  return {
    ...row,
    price_inr: priceInr,
    price: priceInr,
    features: Array.isArray(row.features) ? row.features : JSON.parse(row.features || "[]"),
  };
}

/**
 * Creates Razorpay Order for a driver's selected subscription plan
 * Price is ALWAYS validated from the database, never trusted from client
 */
async function createSubscriptionOrder(driverId, planId) {
  const plan = await getPlanById(planId);
  if (!plan || !plan.is_active) {
    throw new Error("Invalid or inactive subscription plan.");
  }

  // Verify driver existence
  const dRes = await query("SELECT id, name, phone, email FROM drivers WHERE id = $1", [driverId]);
  if (dRes.rows.length === 0) {
    throw new Error("Driver account not found.");
  }
  const driver = dRes.rows[0];

  const subscriptionId = `sub_${uuidv4().replace(/-/g, "").substring(0, 16)}`;
  let orderId = `order_${uuidv4().replace(/-/g, "").substring(0, 16)}`;

  // Try creating an actual order with Razorpay Node.js SDK if credentials are present
  const rzp = razorpayConfig.getClient();
  if (rzp) {
    try {
      const rzpOrder = await rzp.orders.create({
        amount: plan.price_minor, // integer in paise (e.g. 49900 = ₹499.00)
        currency: "INR",
        receipt: subscriptionId,
        notes: {
          driver_id: driverId,
          plan_id: plan.id,
          plan_name: plan.name,
        },
      });
      if (rzpOrder && rzpOrder.id) {
        orderId = rzpOrder.id;
        console.log(`[RAZORPAY] Created live/test Razorpay Order: ${orderId} for Plan: ${plan.name}`);
      }
    } catch (rzpErr) {
      console.warn("[RAZORPAY WARNING] Order creation via Razorpay API failed:", rzpErr.message);
      // Fallback to local order ID in case of invalid network/sandbox in unit tests
    }
  }

  // Create pending subscription record in PostgreSQL
  await query(
    `INSERT INTO driver_subscriptions (
       id, driver_id, plan_id, plan_name, duration_days, price_minor, currency,
       status, payment_status, razorpay_order_id, created_at, updated_at
     ) VALUES ($1, $2, $3, $4, $5, $6, 'INR', 'pending_payment', 'created', $7, NOW(), NOW())`,
    [subscriptionId, driverId, plan.id, plan.name, plan.duration_days, plan.price_minor, orderId]
  );

  return {
    success: true,
    id: orderId,
    order_id: orderId,
    subscription_id: subscriptionId,
    amount: plan.price_minor,
    amount_minor: plan.price_minor,
    amount_inr: plan.price_inr,
    price: plan.price_inr,
    plan_name: plan.name,
    currency: "INR",
    plan: {
      id: plan.id,
      name: plan.name,
      duration_days: plan.duration_days,
      price: plan.price_inr,
      price_inr: plan.price_inr,
      price_minor: plan.price_minor,
    },
    driver: {
      id: driver.id,
      name: driver.name,
      phone: driver.phone,
      email: driver.email || "",
    },
    key_id: razorpayConfig.keyId() || process.env.RAZORPAY_KEY_ID || "rzp_test_saffar_demo",
  };
}

/**
 * Verifies Razorpay payment signature and marks subscription as pending_approval
 */
async function verifySubscriptionPayment({
  driverId,
  subscriptionId,
  razorpayOrderId,
  razorpayPaymentId,
  razorpaySignature,
}) {
  const isValid = verifyRazorpaySignature({
    orderId: razorpayOrderId,
    paymentId: razorpayPaymentId,
    signature: razorpaySignature,
  });

  if (!isValid) {
    throw new Error("Invalid Razorpay payment signature.");
  }

  const client = await pool.connect();
  try {
    await client.query("BEGIN;");

    // Fetch subscription record with lock
    const subRes = await client.query(
      `SELECT id, driver_id, plan_id, plan_name, duration_days, price_minor, status, payment_status
       FROM driver_subscriptions
       WHERE (id = $1 OR razorpay_order_id = $2) AND driver_id = $3
       FOR UPDATE;`,
      [subscriptionId, razorpayOrderId, driverId]
    );

    if (subRes.rows.length === 0) {
      await client.query("ROLLBACK;");
      throw new Error("Subscription order record not found.");
    }

    const sub = subRes.rows[0];

    // Idempotency: if already captured, return success
    if (sub.payment_status === "captured" && sub.status === "pending_approval") {
      await client.query("COMMIT;");
      return {
        success: true,
        message: "Payment already verified and awaiting Super Admin approval.",
        subscription_id: sub.id,
        status: sub.status,
      };
    }

    // Update subscription: payment captured, status pending_approval
    await client.query(
      `UPDATE driver_subscriptions
       SET payment_status = 'captured',
           status = 'pending_approval',
           razorpay_payment_id = $1,
           razorpay_signature = $2,
           updated_at = NOW()
       WHERE id = $3;`,
      [razorpayPaymentId, razorpaySignature, sub.id]
    );

    // Update driver table state
    await client.query(
      `UPDATE drivers
       SET subscription_status = 'pending_approval',
           is_online = false
       WHERE id = $1;`,
      [driverId]
    );

    // Record in subscription_payments audit table
    const auditPaymentId = `spay_${uuidv4().replace(/-/g, "").substring(0, 16)}`;
    await client.query(
      `INSERT INTO subscription_payments (
         id, subscription_id, driver_id, amount_minor, currency, gateway,
         gateway_order_id, gateway_payment_id, gateway_signature, status, idempotency_key, created_at
       ) VALUES ($1, $2, $3, $4, 'INR', 'RAZORPAY', $5, $6, $7, 'CAPTURED', $8, NOW())
       ON CONFLICT (idempotency_key) DO NOTHING;`,
      [
        auditPaymentId,
        sub.id,
        driverId,
        sub.price_minor,
        razorpayOrderId,
        razorpayPaymentId,
        razorpaySignature,
        `idem_sub_${sub.id}_${razorpayPaymentId}`,
      ]
    );

    await client.query("COMMIT;");

    return {
      success: true,
      message: "Payment verified successfully. Subscription is now pending Super Admin approval.",
      subscription_id: sub.id,
      status: "pending_approval",
    };
  } catch (err) {
    await client.query("ROLLBACK;");
    throw err;
  } finally {
    client.release();
  }
}

/**
 * Super Admin Approves Driver Subscription (Transactional)
 * Sets subscription to active, determines start_date and end_date (stacks renewal if existing active),
 * and activates driver account.
 */
async function approveSubscription({ subscriptionId, adminId, adminName = "Super Admin" }) {
  const client = await pool.connect();
  try {
    await client.query("BEGIN;");

    const subRes = await client.query(
      `SELECT s.id, s.driver_id, s.plan_name, s.duration_days, s.price_minor, s.status, s.payment_status,
              d.name as driver_name, d.phone as driver_phone, d.verification_status
       FROM driver_subscriptions s
       JOIN drivers d ON s.driver_id = d.id
       WHERE s.id = $1
       FOR UPDATE;`,
      [subscriptionId]
    );

    if (subRes.rows.length === 0) {
      await client.query("ROLLBACK;");
      throw new Error("Subscription not found.");
    }

    const sub = subRes.rows[0];

    // Invariant: payment must be captured
    if (sub.payment_status !== "captured") {
      await client.query("ROLLBACK;");
      throw new Error("Cannot approve subscription: Payment has not been captured.");
    }

    // Invariant: driver documents must be approved
    const docStatus = (sub.verification_status || "").toLowerCase();
    if (docStatus !== "approved") {
      await client.query("ROLLBACK;");
      throw new Error(`Cannot approve subscription: Driver compliance documents are '${sub.verification_status}'. Super Admin must approve documents first.`);
    }

    // Check for existing active subscription to implement clean renewal stacking
    const existingActive = await client.query(
      `SELECT id, end_date FROM driver_subscriptions
       WHERE driver_id = $1 AND status = 'active' AND end_date > NOW() AND id != $2
       ORDER BY end_date DESC LIMIT 1;`,
      [sub.driver_id, subscriptionId]
    );

    let startDate = new Date();
    if (existingActive.rows.length > 0 && existingActive.rows[0].end_date) {
      const activeEnd = new Date(existingActive.rows[0].end_date);
      if (activeEnd > startDate) {
        startDate = activeEnd; // Stack onto existing active period!
      }
    }

    const endDate = new Date(startDate.getTime() + sub.duration_days * 24 * 60 * 60 * 1000);

    // 1. Update subscription status to active
    await client.query(
      `UPDATE driver_subscriptions
       SET status = 'active',
           start_date = $1,
           end_date = $2,
           approved_by = $3,
           approved_at = NOW(),
           updated_at = NOW()
       WHERE id = $4;`,
      [startDate.toISOString(), endDate.toISOString(), adminId, subscriptionId]
    );

    // 2. Update driver status to active and approve KYC & vehicles
    await client.query(
      `UPDATE drivers
       SET subscription_status = 'active',
           verification_status = 'approved',
           active = true,
           active_subscription_id = $1,
           subscription_end_date = $2
       WHERE id = $3;`,
      [subscriptionId, endDate.toISOString(), sub.driver_id]
    );

    // Also ensure active driver vehicle is approved for duty
    await client.query(
      `UPDATE driver_vehicles
       SET verification_status = 'approved'
       WHERE driver_id = $1 AND is_active = true AND verification_status = 'pending';`,
      [sub.driver_id]
    );

    // 3. Record Admin Audit Log
    const auditId = `audit_${uuidv4().replace(/-/g, "").substring(0, 16)}`;
    await client.query(
      `INSERT INTO admin_audit_logs (id, admin_id, admin_name, action, target_type, target_id, details, created_at)
       VALUES ($1, $2, $3, 'SUBSCRIPTION_APPROVED', 'driver_subscription', $4, $5, NOW());`,
      [
        auditId,
        adminId,
        adminName,
        subscriptionId,
        `Approved ${sub.plan_name} (${sub.duration_days} days) for driver ${sub.driver_name} (${sub.driver_phone}). Valid until ${endDate.toISOString()}`,
      ]
    );

    await client.query("COMMIT;");

    return {
      success: true,
      message: `Subscription approved successfully. Driver is now active until ${endDate.toLocaleDateString()}.`,
      subscription: {
        id: subscriptionId,
        status: "active",
        start_date: startDate.toISOString(),
        end_date: endDate.toISOString(),
      },
    };
  } catch (err) {
    await client.query("ROLLBACK;");
    throw err;
  } finally {
    client.release();
  }
}

/**
 * Super Admin Rejects Driver Subscription
 */
async function rejectSubscription({ subscriptionId, adminId, adminName = "Super Admin", reason }) {
  const client = await pool.connect();
  try {
    await client.query("BEGIN;");

    const subRes = await client.query(
      `SELECT s.id, s.driver_id, s.plan_name, d.name as driver_name
       FROM driver_subscriptions s
       JOIN drivers d ON s.driver_id = d.id
       WHERE s.id = $1
       FOR UPDATE;`,
      [subscriptionId]
    );

    if (subRes.rows.length === 0) {
      await client.query("ROLLBACK;");
      throw new Error("Subscription not found.");
    }

    const sub = subRes.rows[0];

    await client.query(
      `UPDATE driver_subscriptions
       SET status = 'rejected',
           rejection_reason = $1,
           updated_at = NOW()
       WHERE id = $2;`,
      [reason || "Documents or payment verification issue.", subscriptionId]
    );

    // If driver has no other active subscription, set subscription_status = 'rejected' and offline
    const otherActive = await client.query(
      `SELECT id FROM driver_subscriptions
       WHERE driver_id = $1 AND status = 'active' AND end_date > NOW() AND id != $2
       LIMIT 1;`,
      [sub.driver_id, subscriptionId]
    );

    if (otherActive.rows.length === 0) {
      await client.query(
        `UPDATE drivers
         SET subscription_status = 'rejected',
             is_online = false
         WHERE id = $1;`,
        [sub.driver_id]
      );
    }

    // Audit log
    const auditId = `audit_${uuidv4().replace(/-/g, "").substring(0, 16)}`;
    await client.query(
      `INSERT INTO admin_audit_logs (id, admin_id, admin_name, action, target_type, target_id, details, created_at)
       VALUES ($1, $2, $3, 'SUBSCRIPTION_REJECTED', 'driver_subscription', $4, $5, NOW());`,
      [
        auditId,
        adminId,
        adminName,
        subscriptionId,
        `Rejected subscription for driver ${sub.driver_name}. Reason: ${reason || "Unspecified"}`,
      ]
    );

    await client.query("COMMIT;");

    return {
      success: true,
      message: "Subscription rejected.",
    };
  } catch (err) {
    await client.query("ROLLBACK;");
    throw err;
  } finally {
    client.release();
  }
}

/**
 * Checks and updates expired subscriptions across the platform.
 * Takes expired drivers offline in PostgreSQL and Redis.
 */
async function expireOutdatedSubscriptions() {
  try {
    const expiredRes = await query(
      `UPDATE driver_subscriptions
       SET status = 'expired', updated_at = NOW()
       WHERE status = 'active' AND end_date <= NOW()
       RETURNING id, driver_id;`
    );

    if (expiredRes.rows.length > 0) {
      const driverIds = [...new Set(expiredRes.rows.map((r) => r.driver_id))];
      for (const dId of driverIds) {
        // Check if driver has any other active subscription
        const activeCheck = await query(
          `SELECT id, end_date FROM driver_subscriptions
           WHERE driver_id = $1 AND status = 'active' AND end_date > NOW()
           ORDER BY end_date DESC LIMIT 1;`,
          [dId]
        );

        if (activeCheck.rows.length === 0) {
          // Driver has expired entirely: mark status expired, take offline
          await query(
            `UPDATE drivers
             SET subscription_status = 'expired',
                 active_subscription_id = NULL,
                 is_online = false
             WHERE id = $1;`,
            [dId]
          );

          // Eject from Redis
          try {
            const { setDriverOffline } = require("./driverLocationService");
            await setDriverOffline(dId).catch(() => {});
          } catch (_) {}
        } else {
          // Point to the remaining active subscription
          await query(
            `UPDATE drivers
             SET active_subscription_id = $1,
                 subscription_end_date = $2
             WHERE id = $3;`,
            [activeCheck.rows[0].id, activeCheck.rows[0].end_date, dId]
          );
        }
      }
    }

    return {
      expiredCount: expiredRes.rows.length,
    };
  } catch (err) {
    console.error("Error in expireOutdatedSubscriptions:", err);
    return { expiredCount: 0, error: err.message };
  }
}

/**
 * Fetches driver's current subscription status and active details
 */
async function getDriverSubscriptionStatus(driverId) {
  // First run quick expiry check on driver
  await query(
    `UPDATE driver_subscriptions
     SET status = 'expired', updated_at = NOW()
     WHERE driver_id = $1 AND status = 'active' AND end_date <= NOW();`,
    [driverId]
  );

  const res = await query(
    `SELECT s.id, s.plan_id, s.plan_name, s.duration_days, s.price_minor, s.currency,
            s.status, s.payment_status, s.razorpay_order_id, s.razorpay_payment_id,
            s.start_date, s.end_date, s.rejection_reason, s.created_at,
            d.verification_status as kyc_status, d.is_online
     FROM drivers d
     LEFT JOIN driver_subscriptions s ON (
       s.id = (
         SELECT id FROM driver_subscriptions 
         WHERE driver_id = d.id 
         ORDER BY 
           CASE status 
             WHEN 'active' THEN 1 
             WHEN 'pending_approval' THEN 2 
             WHEN 'pending_payment' THEN 3 
             ELSE 4 
           END,
           created_at DESC 
         LIMIT 1
       )
     )
     WHERE d.id = $1`,
    [driverId]
  );

  if (res.rows.length === 0) {
    throw new Error("Driver not found.");
  }

  const row = res.rows[0];
  const hasSub = row.id != null;
  const now = new Date();
  const endDate = row.end_date ? new Date(row.end_date) : null;
  const isExpired = endDate ? endDate <= now : false;
  const daysRemaining = endDate && !isExpired ? Math.ceil((endDate - now) / (1000 * 60 * 60 * 24)) : 0;

  let effectiveStatus = "no_subscription";
  if (hasSub) {
    if (row.status === "active" && !isExpired) {
      effectiveStatus = "active";
    } else if (isExpired || row.status === "expired") {
      effectiveStatus = "expired";
    } else {
      effectiveStatus = row.status;
    }
  }

  // Fetch complete subscription history for driver
  const historyRes = await query(
    `SELECT s.id, s.plan_id, s.plan_name, s.duration_days, s.price_minor, s.currency,
            s.status, s.payment_status, s.razorpay_order_id, s.razorpay_payment_id,
            s.start_date, s.end_date, s.rejection_reason, s.created_at
     FROM driver_subscriptions s
     WHERE s.driver_id = $1
     ORDER BY s.created_at DESC`,
    [driverId]
  );

  const history = historyRes.rows.map((r) => {
    const priceInr = (r.price_minor || 0) / 100.0;
    return {
      id: r.id,
      plan_id: r.plan_id,
      plan_name: r.plan_name,
      duration_days: r.duration_days,
      price_minor: r.price_minor,
      price_inr: priceInr,
      amount_paid: priceInr,
      currency: r.currency || "INR",
      status: r.status,
      payment_status: r.payment_status,
      razorpay_order_id: r.razorpay_order_id,
      razorpay_payment_id: r.razorpay_payment_id,
      payment_id: r.razorpay_payment_id || r.razorpay_order_id,
      start_date: r.start_date,
      end_date: r.end_date,
      rejection_reason: r.rejection_reason,
      created_at: r.created_at,
    };
  });

  // Find active and pending subscriptions specifically
  const activeSubRow = history.find((h) => h.status === "active" && h.end_date && new Date(h.end_date) > now);
  const pendingSubRow = history.find((h) => h.status === "pending_approval");

  const latestSub = hasSub
    ? {
        id: row.id,
        plan_id: row.plan_id,
        plan_name: row.plan_name,
        duration_days: row.duration_days,
        price_minor: row.price_minor,
        price_inr: (row.price_minor || 0) / 100.0,
        amount_paid: (row.price_minor || 0) / 100.0,
        payment_status: row.payment_status,
        razorpay_order_id: row.razorpay_order_id,
        razorpay_payment_id: row.razorpay_payment_id,
        start_date: row.start_date,
        end_date: row.end_date,
        days_remaining: daysRemaining,
        rejection_reason: row.rejection_reason,
        created_at: row.created_at,
      }
    : null;

  const activeSubData = activeSubRow
    ? {
        ...activeSubRow,
        days_remaining: activeSubRow.end_date ? Math.ceil((new Date(activeSubRow.end_date) - now) / (1000 * 60 * 60 * 24)) : 0,
      }
    : (effectiveStatus === "active" ? latestSub : null);

  const pendingSubData = pendingSubRow || (effectiveStatus === "pending_approval" ? latestSub : null);

  return {
    success: true,
    has_subscription: hasSub,
    status: effectiveStatus,
    subscription_status: effectiveStatus,
    kyc_status: row.kyc_status || "pending",
    is_online: row.is_online || false,
    can_go_online: effectiveStatus === "active" && (row.kyc_status || "").toLowerCase() === "approved",
    days_remaining: daysRemaining,
    active_subscription: activeSubData,
    pending_subscription: pendingSubData,
    subscription: latestSub,
    history: history,
  };
}

module.exports = {
  verifyRazorpaySignature,
  verifyRazorpayWebhookSignature,
  getActivePlans,
  getPlanById,
  createSubscriptionOrder,
  verifySubscriptionPayment,
  approveSubscription,
  rejectSubscription,
  expireOutdatedSubscriptions,
  getDriverSubscriptionStatus,
};
