const Razorpay = require("razorpay");
const crypto = require("crypto");

/**
 * Razorpay Environment Variables & Initialization
 */
const keyId = (process.env.RAZORPAY_KEY_ID || "").trim();
const keySecret = (process.env.RAZORPAY_KEY_SECRET || "").trim();
const webhookSecret = (process.env.RAZORPAY_WEBHOOK_SECRET || "").trim();

let razorpayClient = null;

if (keyId && keySecret) {
  try {
    razorpayClient = new Razorpay({
      key_id: keyId,
      key_secret: keySecret,
    });
    console.log("[RAZORPAY] Razorpay client initialized successfully (Mode: Test/Live).");
  } catch (err) {
    console.error("[RAZORPAY] Error initializing Razorpay client:", err.message);
  }
} else {
  console.warn(
    "[RAZORPAY WARNING] RAZORPAY_KEY_ID or RAZORPAY_KEY_SECRET is not configured in .env. Mock mode active for unit tests."
  );
}

/**
 * Checks whether active Razorpay credentials are set
 */
function isConfigured() {
  return Boolean(keyId && keySecret && razorpayClient);
}

/**
 * Returns active Razorpay SDK client or throws error
 */
function getClient() {
  if (!razorpayClient) {
    // Attempt re-init in case env was loaded later
    const freshKey = (process.env.RAZORPAY_KEY_ID || "").trim();
    const freshSecret = (process.env.RAZORPAY_KEY_SECRET || "").trim();
    if (freshKey && freshSecret) {
      razorpayClient = new Razorpay({ key_id: freshKey, key_secret: freshSecret });
      return razorpayClient;
    }
    return null;
  }
  return razorpayClient;
}

/**
 * Validates Razorpay Checkout Payment Signature using HMAC SHA256 timing-safe comparison
 * Expected message: `${orderId}|${paymentId}`
 */
function verifyPaymentSignature({ orderId, paymentId, signature }) {
  if (!orderId || !paymentId || !signature) return false;
  const secret = process.env.RAZORPAY_KEY_SECRET || keySecret || "saffar_razorpay_secret_test";
  const expectedSignature = crypto
    .createHmac("sha256", secret)
    .update(`${orderId}|${paymentId}`)
    .digest("hex");

  try {
    return crypto.timingSafeEqual(
      Buffer.from(expectedSignature, "utf8"),
      Buffer.from(signature, "utf8")
    );
  } catch (_) {
    return false;
  }
}

/**
 * Validates Razorpay Webhook Signature using HMAC SHA256 timing-safe comparison
 * Note: Must be validated using the EXACT raw body received before JSON parsing!
 */
function verifyWebhookSignature(rawBody, signature) {
  if (!rawBody || !signature) return false;
  const secret = process.env.RAZORPAY_WEBHOOK_SECRET || webhookSecret || "saffar_webhook_secret_2026";
  const bodyString = typeof rawBody === "string" ? rawBody : JSON.stringify(rawBody);
  const expectedSignature = crypto
    .createHmac("sha256", secret)
    .update(bodyString)
    .digest("hex");

  try {
    return crypto.timingSafeEqual(
      Buffer.from(expectedSignature, "utf8"),
      Buffer.from(signature, "utf8")
    );
  } catch (_) {
    return false;
  }
}

module.exports = {
  getClient,
  isConfigured,
  verifyPaymentSignature,
  verifyWebhookSignature,
  keyId: () => (process.env.RAZORPAY_KEY_ID || keyId || "").trim(),
  keySecret: () => (process.env.RAZORPAY_KEY_SECRET || keySecret || "").trim(),
  webhookSecret: () => (process.env.RAZORPAY_WEBHOOK_SECRET || webhookSecret || "").trim(),
};
