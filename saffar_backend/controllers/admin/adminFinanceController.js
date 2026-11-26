const { query } = require("../../database");

async function getFinancialOverview(req, res) {
  try {
    const revRes = await query(`
      SELECT 
        COALESCE(SUM(price), 0.0) as gross_revenue,
        COUNT(*) as total_completed_rides,
        COALESCE(SUM(tip_amount), 0.0) as total_tips
      FROM rides 
      WHERE status = 'completed';
    `);

    const gross = parseFloat(revRes.rows[0]?.gross_revenue || 0);
    const driverPayouts = gross; // 100% of ride fares belong to drivers under subscription model

    // Query subscription revenue
    const subRes = await query(`
      SELECT 
        COALESCE(SUM(price_minor) FILTER (WHERE payment_status = 'captured'), 0) / 100.0 as subscription_revenue,
        COUNT(*) FILTER (WHERE payment_status = 'captured') as paid_subscriptions,
        COUNT(*) FILTER (WHERE status = 'active' AND end_date > NOW()) as active_subscribers
      FROM driver_subscriptions;
    `);
    const subRevenue = parseFloat(subRes.rows[0]?.subscription_revenue || 0);
    const activeSubscribers = parseInt(subRes.rows[0]?.active_subscribers || 0);

    // Recent 15 completed financial transactions (0% platform commission)
    const txRes = await query(`
      SELECT 
        r.id as ride_id,
        r.price as amount,
        0.00 as commission,
        r.price as driver_share,
        r.payment_method,
        r.end_time as completed_at,
        u.name as customer_name,
        d.name as driver_name,
        d.vehicle_number
      FROM rides r
      JOIN users u ON r.user_id = u.id
      JOIN drivers d ON r.driver_id = d.id
      WHERE r.status = 'completed'
      ORDER BY r.end_time DESC
      LIMIT 15;
    `);

    return res.status(200).json({
      success: true,
      data: {
        grossRevenue: gross,
        platformCommission: 0,
        subscriptionRevenue: subRevenue,
        activeSubscribers: activeSubscribers,
        driverPayouts: driverPayouts,
        totalCompletedRides: parseInt(revRes.rows[0]?.total_completed_rides || 0),
        transactions: txRes.rows,
      },
    });
  } catch (err) {
    return res.status(500).json({ success: false, message: err.message });
  }
}

async function getDriverSettlements(req, res) {
  try {
    const settlementsRes = await query(`
      SELECT 
        s.*,
        d.name as driver_name,
        d.phone as driver_phone,
        d.vehicle_number
      FROM driver_settlements s
      JOIN drivers d ON s.driver_id = d.id
      ORDER BY s.created_at DESC;
    `);

    return res.status(200).json({
      success: true,
      data: settlementsRes.rows,
    });
  } catch (err) {
    return res.status(500).json({ success: false, message: err.message });
  }
}

module.exports = {
  getFinancialOverview,
  getDriverSettlements,
};

