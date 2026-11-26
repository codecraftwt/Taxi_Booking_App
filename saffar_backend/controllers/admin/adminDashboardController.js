const { query } = require("../../database");
const redisService = require("../../services/redisService");

async function getDashboardStats(req, res) {
  try {
    // 1. Driver Statistics
    const driverStatsRes = await query(`
      SELECT 
        COUNT(*) as total_drivers,
        COUNT(*) FILTER (WHERE verification_status = 'approved' AND active = true) as approved_drivers,
        COUNT(*) FILTER (WHERE verification_status = 'pending') as pending_drivers,
        COUNT(*) FILTER (WHERE verification_status = 'rejected') as rejected_drivers,
        COUNT(*) FILTER (WHERE active = false) as suspended_drivers,
        COUNT(*) FILTER (WHERE is_online = true) as online_drivers,
        COUNT(*) FILTER (WHERE is_online = false OR is_online IS NULL) as offline_drivers
      FROM drivers;
    `);

    // 2. Rides Statistics
    const rideStatsRes = await query(`
      SELECT 
        COUNT(*) as total_rides,
        COUNT(*) FILTER (WHERE status = 'completed') as completed_rides,
        COUNT(*) FILTER (WHERE cancelled = true OR status = 'cancelled') as cancelled_rides,
        COUNT(*) FILTER (WHERE status IN ('driver_assigned', 'arrived', 'ongoing', 'trip_started')) as active_rides,
        COUNT(*) FILTER (WHERE status = 'searching') as searching_rides,
        COALESCE(SUM(price) FILTER (WHERE status = 'completed'), 0) as total_revenue,
        COALESCE(SUM(price) FILTER (WHERE status = 'completed' AND DATE(start_time) = CURRENT_DATE), 0) as today_revenue
      FROM rides;
    `);

    // 3. Customer Statistics
    const userStatsRes = await query(`
      SELECT 
        COUNT(*) as total_customers,
        COALESCE(SUM(wallet_balance), 0) as total_wallet_balance
      FROM users;
    `);

    // 4. Pending Document Count
    const docStatsRes = await query(`
      SELECT COUNT(*) as pending_documents FROM driver_documents WHERE verification_status = 'pending';
    `);

    // 5. Vehicle Category Breakdown (Fleet)
    const categoryStatsRes = await query(`
      SELECT 
        COALESCE(category, 'Auto') as category,
        COUNT(*) as driver_count
      FROM driver_vehicles
      GROUP BY category;
    `);

    // 6. Recent Drivers (5)
    const recentDriversRes = await query(`
      SELECT 
        d.id, d.name, d.phone, d.email, d.vehicle_name, d.vehicle_number, 
        d.verification_status, d.is_online, d.active, d.created_at,
        COALESCE(dv.category, 'Auto') as category
      FROM drivers d
      LEFT JOIN driver_vehicles dv ON d.id = dv.driver_id
      ORDER BY d.created_at DESC
      LIMIT 5;
    `);

    // 7. Subscription Metrics
    const subStatsRes = await query(`
      SELECT 
        COUNT(*) as total_subscriptions,
        COUNT(*) FILTER (WHERE status = 'active' AND end_date > NOW()) as active_subscriptions,
        COUNT(*) FILTER (WHERE status = 'pending_approval' AND payment_status = 'captured') as pending_subscriptions,
        COUNT(*) FILTER (WHERE status = 'expired' OR end_date <= NOW()) as expired_subscriptions,
        COALESCE(SUM(price_minor) FILTER (WHERE payment_status = 'captured'), 0) / 100.0 as subscription_revenue,
        COALESCE(SUM(price_minor) FILTER (WHERE payment_status = 'captured' AND DATE(created_at) = CURRENT_DATE), 0) / 100.0 as today_subscription_revenue
      FROM driver_subscriptions;
    `);

    const driverStats = driverStatsRes.rows[0];
    const rideStats = rideStatsRes.rows[0];
    const userStats = userStatsRes.rows[0];
    const subStats = subStatsRes.rows[0];
    const totalRev = parseFloat(rideStats.total_revenue || 0);
    const todayRev = parseFloat(rideStats.today_revenue || 0);
    const subRevenue = parseFloat(subStats.subscription_revenue || 0);
    const todaySubRevenue = parseFloat(subStats.today_subscription_revenue || 0);

    return res.status(200).json({
      success: true,
      data: {
        summary: {
          totalDrivers: parseInt(driverStats.total_drivers || 0),
          approvedDrivers: parseInt(driverStats.approved_drivers || 0),
          pendingDrivers: parseInt(driverStats.pending_drivers || 0),
          rejectedDrivers: parseInt(driverStats.rejected_drivers || 0),
          suspendedDrivers: parseInt(driverStats.suspended_drivers || 0),
          onlineDrivers: parseInt(driverStats.online_drivers || 0),
          offlineDrivers: parseInt(driverStats.offline_drivers || 0),
          totalCustomers: parseInt(userStats.total_customers || 0),
          totalRides: parseInt(rideStats.total_rides || 0),
          completedRides: parseInt(rideStats.completed_rides || 0),
          cancelledRides: parseInt(rideStats.cancelled_rides || 0),
          activeRides: parseInt(rideStats.active_rides || 0),
          totalRevenue: Math.round(totalRev),
          todayRevenue: Math.round(todayRev),
          platformCommission: 0, // 0% per-ride commission under 100% subscription model
          subscriptionRevenue: Math.round(subRevenue),
          todaySubscriptionRevenue: Math.round(todaySubRevenue),
          activeSubscriptions: parseInt(subStats.active_subscriptions || 0),
          pendingSubscriptions: parseInt(subStats.pending_subscriptions || 0),
          expiredSubscriptions: parseInt(subStats.expired_subscriptions || 0),
          pendingDocuments: parseInt(docStatsRes.rows[0]?.pending_documents || 0),
        },
        categoryBreakdown: categoryStatsRes.rows,
        recentDrivers: recentDriversRes.rows,
      },
    });
  } catch (err) {
    console.error("[DASHBOARD STATS ERROR]", err);
    return res.status(500).json({
      success: false,
      message: "Failed to aggregate dashboard metrics: " + err.message,
    });
  }
}

module.exports = {
  getDashboardStats,
};

