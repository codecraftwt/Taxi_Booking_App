const subscriptionService = require("../../services/subscriptionService");
const { query } = require("../../database");

/**
 * GET /api/subscription/plans
 * Public / Driver: Fetch all active subscription plans
 */
const getPlans = async (req, res) => {
  try {
    const plans = await subscriptionService.getActivePlans();
    return res.status(200).json({
      success: true,
      message: "Subscription plans fetched successfully.",
      plans,
    });
  } catch (err) {
    console.error("Error in getPlans:", err);
    return res.status(500).json({
      error: { code: "SERVER_ERROR", message: err.message },
    });
  }
};

/**
 * POST /api/driver/subscription/create-order
 * Driver: Create Razorpay order for selected subscription plan
 */
const createOrder = async (req, res) => {
  try {
    const driverId = req.user.id;
    const { plan_id } = req.body;

    if (!plan_id) {
      return res.status(400).json({
        error: { code: "EMPTY_PARAM", message: "Missing required parameter: plan_id." },
      });
    }

    const orderData = await subscriptionService.createSubscriptionOrder(driverId, plan_id);
    return res.status(200).json({
      success: true,
      order: orderData,
      ...orderData,
    });
  } catch (err) {
    console.error("Error in createOrder:", err);
    return res.status(400).json({
      error: { code: "ORDER_CREATION_FAILED", message: err.message },
    });
  }
};

/**
 * POST /api/driver/subscription/verify-payment
 * Driver: Verify Razorpay signature and submit subscription for admin approval
 */
const verifyPayment = async (req, res) => {
  try {
    const driverId = req.user.id;
    const {
      subscription_id,
      razorpay_order_id,
      razorpay_payment_id,
      razorpay_signature,
    } = req.body;

    if (!razorpay_order_id || !razorpay_payment_id || !razorpay_signature) {
      return res.status(400).json({
        error: {
          code: "EMPTY_PARAM",
          message: "razorpay_order_id, razorpay_payment_id, and razorpay_signature are required.",
        },
      });
    }

    const result = await subscriptionService.verifySubscriptionPayment({
      driverId,
      subscriptionId: subscription_id,
      razorpayOrderId: razorpay_order_id,
      razorpayPaymentId: razorpay_payment_id,
      razorpaySignature: razorpay_signature,
    });

    return res.status(200).json(result);
  } catch (err) {
    console.error("Error in verifyPayment:", err);
    return res.status(400).json({
      error: { code: "PAYMENT_VERIFICATION_FAILED", message: err.message },
    });
  }
};

/**
 * GET /api/driver/subscription/status
 * Driver: Get current active subscription details, days remaining, and account gate status
 */
const getStatus = async (req, res) => {
  try {
    const driverId = req.user.id;
    const statusData = await subscriptionService.getDriverSubscriptionStatus(driverId);
    return res.status(200).json({
      success: true,
      ...statusData,
    });
  } catch (err) {
    console.error("Error in getStatus:", err);
    return res.status(500).json({
      error: { code: "SERVER_ERROR", message: err.message },
    });
  }
};

/**
 * GET /api/driver/subscription/history
 * Driver: List past subscription and payment history
 */
const getHistory = async (req, res) => {
  try {
    const driverId = req.user.id;
    const result = await query(
      `SELECT s.id, s.plan_id, s.plan_name, s.duration_days, s.price_minor, s.currency,
              s.status, s.payment_status, s.razorpay_order_id, s.razorpay_payment_id,
              s.start_date, s.end_date, s.rejection_reason, s.created_at
       FROM driver_subscriptions s
       WHERE s.driver_id = $1
       ORDER BY s.created_at DESC`,
      [driverId]
    );

    return res.status(200).json({
      success: true,
      subscriptions: result.rows.map((row) => ({
        ...row,
        price_inr: (row.price_minor || 0) / 100.0,
      })),
    });
  } catch (err) {
    console.error("Error in getHistory:", err);
    return res.status(500).json({
      error: { code: "SERVER_ERROR", message: err.message },
    });
  }
};

/**
 * POST /api/webhooks/razorpay
 * Razorpay Webhook listener with HMAC verification and idempotency protection
 */
const handleWebhook = async (req, res) => {
  try {
    const signature = req.headers["x-razorpay-signature"];
    const isValid = subscriptionService.verifyRazorpayWebhookSignature(req.rawBody, signature);

    if (!isValid) {
      console.warn("[RAZORPAY WEBHOOK] Invalid signature rejected");
      return res.status(400).json({ error: "Invalid webhook signature" });
    }

    const event = req.body.event;
    const payload = req.body.payload;
    const eventId = req.body.id || `evt_${Date.now()}`;

    console.log(`[RAZORPAY WEBHOOK] Received event: ${event} (Event ID: ${eventId})`);

    // Check duplicate webhook event
    const dupCheck = await query(
      "SELECT id FROM subscription_payments WHERE idempotency_key = $1",
      [`webhook_${eventId}`]
    );
    if (dupCheck.rows.length > 0) {
      console.log(`[RAZORPAY WEBHOOK] Duplicate webhook event ${eventId} ignored.`);
      return res.status(200).json({ status: "ok", duplicate: true });
    }

    if (event === "payment.captured" || event === "order.paid") {
      const paymentEntity = payload.payment?.entity;
      const orderId = paymentEntity?.order_id || payload.order?.entity?.id;
      const paymentId = paymentEntity?.id;
      const amount = paymentEntity?.amount || 0;

      if (orderId && paymentId) {
        // Find subscription by order_id
        const subRes = await query(
          "SELECT id, driver_id, status, price_minor FROM driver_subscriptions WHERE razorpay_order_id = $1",
          [orderId]
        );

        if (subRes.rows.length > 0) {
          const sub = subRes.rows[0];
          if (sub.status === "pending_payment") {
            await query(
              `UPDATE driver_subscriptions 
               SET payment_status = 'captured', status = 'pending_approval', razorpay_payment_id = $1, updated_at = NOW() 
               WHERE id = $2`,
              [paymentId, sub.id]
            );
            await query(
              `UPDATE drivers SET subscription_status = 'pending_approval' WHERE id = $1`,
              [sub.driver_id]
            );
            console.log(`[RAZORPAY WEBHOOK] Subscription ${sub.id} marked pending_approval via webhook.`);
          }

          // Record payment audit entry
          await query(
            `INSERT INTO subscription_payments (
               id, subscription_id, driver_id, amount_minor, currency, gateway,
               gateway_order_id, gateway_payment_id, status, idempotency_key, raw_response, created_at
             ) VALUES ($1, $2, $3, $4, 'INR', 'RAZORPAY', $5, $6, 'CAPTURED', $7, $8, NOW())
             ON CONFLICT (idempotency_key) DO NOTHING;`,
            [
              `spay_${Date.now()}`,
              sub.id,
              sub.driver_id,
              amount || sub.price_minor,
              orderId,
              paymentId,
              `webhook_${eventId}`,
              JSON.stringify(req.body),
            ]
          );
        } else {
          // Check if this order is for a customer ride payment
          try {
            const paymentService = require("../../modules/payments/payment.service");
            const payRes = await query(
              "SELECT id, ride_id, user_id, amount_minor, status FROM payments WHERE gateway_order_id = $1",
              [orderId]
            );
            if (payRes.rows.length > 0) {
              const ridePay = payRes.rows[0];
              if (ridePay.status !== "SUCCESS") {
                await paymentService.verifyAndCapturePayment({
                  rideId: ridePay.ride_id,
                  userId: ridePay.user_id,
                  gatewayOrderId: orderId,
                  gatewayPaymentId: paymentId,
                  gatewaySignature: "webhook_verified",
                  method: paymentEntity?.method?.toUpperCase() || "UPI",
                  idempotencyKey: `webhook_${eventId}`,
                });
                console.log(`[RAZORPAY WEBHOOK] Ride payment ${ridePay.id} for ride ${ridePay.ride_id} captured via webhook.`);
              }
            }
          } catch (payErr) {
            console.error("[RAZORPAY WEBHOOK] Error processing ride payment via webhook:", payErr);
          }
        }
      }
    } else if (event === "payment.failed") {
      const paymentEntity = payload.payment?.entity;
      const orderId = paymentEntity?.order_id;
      const paymentId = paymentEntity?.id;

      if (orderId) {
        await query(
          `UPDATE driver_subscriptions SET payment_status = 'failed', updated_at = NOW() WHERE razorpay_order_id = $1`,
          [orderId]
        );

        const subRes = await query(
          "SELECT id, driver_id, price_minor FROM driver_subscriptions WHERE razorpay_order_id = $1",
          [orderId]
        );
        if (subRes.rows.length > 0) {
          const sub = subRes.rows[0];
          await query(
            `INSERT INTO subscription_payments (
               id, subscription_id, driver_id, amount_minor, currency, gateway,
               gateway_order_id, gateway_payment_id, status, idempotency_key, raw_response, created_at
             ) VALUES ($1, $2, $3, $4, 'INR', 'RAZORPAY', $5, $6, 'FAILED', $7, $8, NOW())
             ON CONFLICT (idempotency_key) DO NOTHING;`,
            [
              `spay_${Date.now()}`,
              sub.id,
              sub.driver_id,
              sub.price_minor,
              orderId,
              paymentId || "failed",
              `webhook_${eventId}`,
              JSON.stringify(req.body),
            ]
          );
        } else {
          await query(
            "UPDATE payments SET status = 'FAILED', updated_at = NOW() WHERE gateway_order_id = $1",
            [orderId]
          );
        }
      }
    }

    return res.status(200).json({ status: "ok" });
  } catch (err) {
    console.error("Error in handleWebhook:", err);
    return res.status(500).json({ error: err.message });
  }
};

module.exports = {
  getPlans,
  createOrder,
  verifyPayment,
  getStatus,
  getHistory,
  handleWebhook,
};
