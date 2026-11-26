const { query } = require("../../database");
const subscriptionService = require("../../services/subscriptionService");
const { v4: uuidv4 } = require("uuid");

/**
 * GET /api/admin/subscriptions
 * Super Admin: Paginated list of all driver subscriptions with status & search filtering
 */
const getSubscriptions = async (req, res) => {
  try {
    const { status = "all", search = "", page = 1, limit = 20 } = req.query;
    const offset = (parseInt(page, 10) - 1) * parseInt(limit, 10);

    let whereClause = "WHERE 1=1";
    const params = [];
    let paramIdx = 1;

    if (status !== "all" && status) {
      whereClause += ` AND s.status = $${paramIdx++}`;
      params.push(status);
    }

    if (search && search.trim().length > 0) {
      whereClause += ` AND (d.name ILIKE $${paramIdx} OR d.phone ILIKE $${paramIdx} OR s.plan_name ILIKE $${paramIdx} OR s.razorpay_payment_id ILIKE $${paramIdx})`;
      params.push(`%${search.trim()}%`);
      paramIdx++;
    }

    const countRes = await query(
      `SELECT COUNT(*) as total
       FROM driver_subscriptions s
       JOIN drivers d ON s.driver_id = d.id
       ${whereClause}`,
      params
    );

    const limitIdx = paramIdx++;
    const offsetIdx = paramIdx++;
    params.push(parseInt(limit, 10), offset);

    const subsRes = await query(
      `SELECT s.id, s.driver_id, s.plan_id, s.plan_name, s.duration_days, s.price_minor, s.currency,
              s.status, s.payment_status, s.razorpay_order_id, s.razorpay_payment_id,
              s.start_date, s.end_date, s.approved_by, s.approved_at, s.rejection_reason, s.created_at,
              d.name as driver_name, d.phone as driver_phone, d.image_url as driver_avatar,
              d.verification_status as kyc_status,
              dv.category as vehicle_category, dv.model as vehicle_model, dv.registration_number
       FROM driver_subscriptions s
       JOIN drivers d ON s.driver_id = d.id
       LEFT JOIN driver_vehicles dv ON d.id = dv.driver_id AND dv.is_active = true
       ${whereClause}
       ORDER BY s.created_at DESC
       LIMIT $${limitIdx} OFFSET $${offsetIdx}`,
      params
    );

    return res.status(200).json({
      success: true,
      subscriptions: subsRes.rows.map((row) => ({
        ...row,
        price_inr: (row.price_minor || 0) / 100.0,
      })),
      pagination: {
        page: parseInt(page, 10),
        limit: parseInt(limit, 10),
        total: parseInt(countRes.rows[0]?.total || 0, 10),
      },
    });
  } catch (err) {
    console.error("Error in getSubscriptions:", err);
    return res.status(500).json({ success: false, message: err.message });
  }
};

/**
 * GET /api/admin/subscriptions/pending
 * Super Admin: Specifically retrieves pending driver subscription applications for approval
 */
const getPendingApplications = async (req, res) => {
  try {
    const result = await query(
      `SELECT s.id, s.driver_id, s.plan_id, s.plan_name, s.duration_days, s.price_minor, s.currency,
              s.status, s.payment_status, s.razorpay_order_id, s.razorpay_payment_id, s.created_at,
              d.name as driver_name, d.phone as driver_phone, d.email as driver_email, d.address as driver_address,
              d.verification_status as kyc_status, d.created_at as driver_registered_at,
              dv.category as vehicle_category, dv.model as vehicle_model, dv.registration_number,
              json_agg(
                DISTINCT jsonb_build_object(
                  'id', dd.id,
                  'type', dd.document_type,
                  'number', dd.document_number,
                  'url', dd.document_url,
                  'status', dd.verification_status,
                  'expiry', dd.expiry_date
                )
              ) FILTER (WHERE dd.id IS NOT NULL) as documents
       FROM driver_subscriptions s
       JOIN drivers d ON s.driver_id = d.id
       LEFT JOIN driver_vehicles dv ON d.id = dv.driver_id AND dv.is_active = true
       LEFT JOIN driver_documents dd ON d.id = dd.driver_id
       WHERE s.status = 'pending_approval' AND s.payment_status = 'captured'
       GROUP BY s.id, d.id, dv.id
       ORDER BY s.created_at ASC`
    );

    return res.status(200).json({
      success: true,
      pending_applications: result.rows.map((row) => ({
        ...row,
        price_inr: (row.price_minor || 0) / 100.0,
        documents: row.documents || [],
      })),
    });
  } catch (err) {
    console.error("Error in getPendingApplications:", err);
    return res.status(500).json({ success: false, message: err.message });
  }
};

/**
 * POST /api/admin/subscriptions/:id/approve
 * Super Admin: Approves driver subscription atomically, sets dates, activates driver
 */
const approveSubscription = async (req, res) => {
  try {
    const { id } = req.params;
    const adminId = req.admin?.id || "admin_super_001";
    const adminName = req.admin?.name || "Super Admin";

    const result = await subscriptionService.approveSubscription({
      subscriptionId: id,
      adminId,
      adminName,
    });

    return res.status(200).json(result);
  } catch (err) {
    console.error("Error in approveSubscription:", err);
    return res.status(400).json({ success: false, message: err.message });
  }
};

/**
 * POST /api/admin/subscriptions/:id/reject
 * Super Admin: Rejects driver subscription with reason
 */
const rejectSubscription = async (req, res) => {
  try {
    const { id } = req.params;
    const { reason } = req.body;
    const adminId = req.admin?.id || "admin_super_001";
    const adminName = req.admin?.name || "Super Admin";

    const result = await subscriptionService.rejectSubscription({
      subscriptionId: id,
      adminId,
      adminName,
      reason,
    });

    return res.status(200).json(result);
  } catch (err) {
    console.error("Error in rejectSubscription:", err);
    return res.status(400).json({ success: false, message: err.message });
  }
};

/**
 * GET /api/admin/subscription-plans
 * Super Admin: List all subscription plans (both active and inactive)
 */
const getPlans = async (req, res) => {
  try {
    const result = await query(
      `SELECT sp.*,
              COUNT(ds.id) as total_subscribers,
              COUNT(ds.id) FILTER (WHERE ds.status = 'active' AND ds.end_date > NOW()) as active_subscribers
       FROM subscription_plans sp
       LEFT JOIN driver_subscriptions ds ON sp.id = ds.plan_id
       GROUP BY sp.id
       ORDER BY sp.duration_days ASC`
    );

    return res.status(200).json({
      success: true,
      plans: result.rows.map((row) => ({
        ...row,
        price_inr: (row.price_minor || 0) / 100.0,
        features: Array.isArray(row.features) ? row.features : JSON.parse(row.features || "[]"),
        total_subscribers: parseInt(row.total_subscribers || 0, 10),
        active_subscribers: parseInt(row.active_subscribers || 0, 10),
      })),
    });
  } catch (err) {
    console.error("Error in getPlans:", err);
    return res.status(500).json({ success: false, message: err.message });
  }
};

/**
 * POST /api/admin/subscription-plans
 * Super Admin: Create a new subscription plan
 */
const createPlan = async (req, res) => {
  try {
    const { name, duration_days, price_inr, description, features = [] } = req.body;

    if (!name || !duration_days || price_inr == null) {
      return res.status(400).json({
        success: false,
        message: "Plan name, duration_days, and price_inr are required.",
      });
    }

    const priceMinor = Math.round(parseFloat(price_inr) * 100);
    const planId = `sub_plan_${uuidv4().replace(/-/g, "").substring(0, 12)}`;

    const insertRes = await query(
      `INSERT INTO subscription_plans (id, name, duration_days, price_minor, currency, description, features, is_active, created_at, updated_at)
       VALUES ($1, $2, $3, $4, 'INR', $5, $6, true, NOW(), NOW())
       RETURNING *`,
      [
        planId,
        name.trim(),
        parseInt(duration_days, 10),
        priceMinor,
        description || "",
        JSON.stringify(Array.isArray(features) ? features : [features]),
      ]
    );

    // Audit log
    await query(
      `INSERT INTO admin_audit_logs (id, admin_id, admin_name, action, target_type, target_id, details, created_at)
       VALUES ($1, $2, $3, 'SUBSCRIPTION_PLAN_CREATED', 'subscription_plan', $4, $5, NOW())`,
      [
        `audit_${uuidv4().substring(0, 16)}`,
        req.admin?.id || "admin_super_001",
        req.admin?.name || "Super Admin",
        planId,
        `Created plan ${name} (₹${price_inr}, ${duration_days} days)`,
      ]
    );

    return res.status(201).json({
      success: true,
      message: "Subscription plan created successfully.",
      plan: {
        ...insertRes.rows[0],
        price_inr: parseFloat(price_inr),
        features: Array.isArray(insertRes.rows[0].features)
          ? insertRes.rows[0].features
          : JSON.parse(insertRes.rows[0].features || "[]"),
      },
    });
  } catch (err) {
    console.error("Error in createPlan:", err);
    return res.status(500).json({ success: false, message: err.message });
  }
};

/**
 * PUT /api/admin/subscription-plans/:id
 * Super Admin: Edit or toggle active status of an existing subscription plan
 */
const updatePlan = async (req, res) => {
  try {
    const { id } = req.params;
    const { name, duration_days, price_inr, description, features, is_active } = req.body;

    const existingRes = await query("SELECT * FROM subscription_plans WHERE id = $1", [id]);
    if (existingRes.rows.length === 0) {
      return res.status(404).json({ success: false, message: "Subscription plan not found." });
    }

    const current = existingRes.rows[0];
    const newName = name !== undefined ? name.trim() : current.name;
    const newDuration = duration_days !== undefined ? parseInt(duration_days, 10) : current.duration_days;
    const newPriceMinor = price_inr !== undefined ? Math.round(parseFloat(price_inr) * 100) : current.price_minor;
    const newDesc = description !== undefined ? description : current.description;
    const newFeatures = features !== undefined ? JSON.stringify(features) : JSON.stringify(current.features);
    const newActive = is_active !== undefined ? Boolean(is_active) : current.is_active;

    const updateRes = await query(
      `UPDATE subscription_plans
       SET name = $1, duration_days = $2, price_minor = $3, description = $4, features = $5, is_active = $6, updated_at = NOW()
       WHERE id = $7
       RETURNING *`,
      [newName, newDuration, newPriceMinor, newDesc, newFeatures, newActive, id]
    );

    // Audit log
    await query(
      `INSERT INTO admin_audit_logs (id, admin_id, admin_name, action, target_type, target_id, details, created_at)
       VALUES ($1, $2, $3, 'SUBSCRIPTION_PLAN_UPDATED', 'subscription_plan', $4, $5, NOW())`,
      [
        `audit_${uuidv4().substring(0, 16)}`,
        req.admin?.id || "admin_super_001",
        req.admin?.name || "Super Admin",
        id,
        `Updated plan ${newName} (₹${newPriceMinor / 100}, active: ${newActive})`,
      ]
    );

    return res.status(200).json({
      success: true,
      message: "Subscription plan updated successfully.",
      plan: {
        ...updateRes.rows[0],
        price_inr: newPriceMinor / 100.0,
        features: Array.isArray(updateRes.rows[0].features)
          ? updateRes.rows[0].features
          : JSON.parse(updateRes.rows[0].features || "[]"),
      },
    });
  } catch (err) {
    console.error("Error in updatePlan:", err);
    return res.status(500).json({ success: false, message: err.message });
  }
};

/**
 * GET /api/admin/subscription-revenue
 * Super Admin: Detailed subscription revenue analytics & breakdowns
 */
const getSubscriptionRevenue = async (req, res) => {
  try {
    // 1. Overall Metrics
    const totalMetricsRes = await query(`
      SELECT 
        COALESCE(SUM(price_minor) FILTER (WHERE payment_status = 'captured'), 0) / 100.0 as total_revenue,
        COALESCE(SUM(price_minor) FILTER (WHERE payment_status = 'captured' AND created_at >= CURRENT_DATE), 0) / 100.0 as today_revenue,
        COALESCE(SUM(price_minor) FILTER (WHERE payment_status = 'captured' AND created_at >= DATE_TRUNC('month', CURRENT_DATE)), 0) / 100.0 as this_month_revenue,
        COUNT(*) FILTER (WHERE payment_status = 'captured') as total_paid_subscriptions,
        COUNT(*) FILTER (WHERE status = 'active' AND end_date > NOW()) as current_active_subscribers,
        COUNT(*) FILTER (WHERE status = 'pending_approval' AND payment_status = 'captured') as pending_approvals,
        COUNT(*) FILTER (WHERE status = 'expired' OR end_date <= NOW()) as expired_subscriptions
      FROM driver_subscriptions;
    `);

    // 2. Revenue Breakdown by Plan
    const planBreakdownRes = await query(`
      SELECT s.plan_name, s.duration_days,
             COUNT(*) as subscriptions_sold,
             COALESCE(SUM(s.price_minor), 0) / 100.0 as revenue_generated
      FROM driver_subscriptions s
      WHERE s.payment_status = 'captured'
      GROUP BY s.plan_name, s.duration_days
      ORDER BY revenue_generated DESC;
    `);

    // 3. Recent 15 Subscription Payments
    const recentPaymentsRes = await query(`
      SELECT s.id as subscription_id, s.plan_name, s.price_minor / 100.0 as amount_inr,
             s.payment_status, s.status as subscription_status, s.razorpay_payment_id,
             s.created_at, d.name as driver_name, d.phone as driver_phone
      FROM driver_subscriptions s
      JOIN drivers d ON s.driver_id = d.id
      WHERE s.payment_status = 'captured'
      ORDER BY s.created_at DESC
      LIMIT 15;
    `);

    const metrics = totalMetricsRes.rows[0];

    return res.status(200).json({
      success: true,
      revenue_summary: {
        total_revenue: parseFloat(metrics.total_revenue || 0),
        today_revenue: parseFloat(metrics.today_revenue || 0),
        this_month_revenue: parseFloat(metrics.this_month_revenue || 0),
        total_paid_subscriptions: parseInt(metrics.total_paid_subscriptions || 0, 10),
        current_active_subscribers: parseInt(metrics.current_active_subscribers || 0, 10),
        pending_approvals: parseInt(metrics.pending_approvals || 0, 10),
        expired_subscriptions: parseInt(metrics.expired_subscriptions || 0, 10),
      },
      plan_breakdown: planBreakdownRes.rows.map((row) => ({
        plan_name: row.plan_name,
        duration_days: parseInt(row.duration_days, 10),
        subscriptions_sold: parseInt(row.subscriptions_sold, 10),
        revenue_generated: parseFloat(row.revenue_generated || 0),
      })),
      recent_payments: recentPaymentsRes.rows,
    });
  } catch (err) {
    console.error("Error in getSubscriptionRevenue:", err);
    return res.status(500).json({ success: false, message: err.message });
  }
};

module.exports = {
  getSubscriptions,
  getPendingApplications,
  approveSubscription,
  rejectSubscription,
  getPlans,
  createPlan,
  updatePlan,
  getSubscriptionRevenue,
};
