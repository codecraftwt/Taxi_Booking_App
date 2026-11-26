require('dotenv').config();
const { query } = require('../database');
const { redisClient, connectRedis } = require('../config/redis');

async function resetAllUsersAndDrivers() {
  console.log('==================================================');
  console.log('⚠️  SAFFAR DATABASE RESET: USERS & DRIVERS CLEANUP');
  console.log('==================================================');

  try {
    // 1. Truncate PostgreSQL tables with CASCADE
    console.log('\n[1/3] Truncating PostgreSQL users and drivers tables (with CASCADE)...');
    
    // TRUNCATE TABLE users, drivers CASCADE will atomically clear:
    // users, drivers, user_profiles, driver_profiles, driver_vehicles, vehicles,
    // driver_documents, driver_availability, driver_locations, driver_earnings,
    // rides, ride_offers, ride_status_history, ride_cancellations, fare_estimates,
    // fare_breakdowns, payments, ratings, etc.
    // Notice: admin_users, fare_configs, app_settings remain untouched!
    await query('TRUNCATE TABLE users, drivers CASCADE;');
    
    // Explicitly clean subscriptions and payments if any records exist
    try {
      await query('TRUNCATE TABLE subscription_payments, driver_subscriptions CASCADE;');
    } catch (e) {}

    // Clean up admin audit logs so Super Admin dashboard is clean
    try {
      await query('TRUNCATE TABLE admin_audit_logs CASCADE;');
    } catch (e) {}

    // Also clean up any lingering wallets or address records associated with rides if needed
    try {
      await query('TRUNCATE TABLE wallets, wallet_transactions CASCADE;');
    } catch (e) {}

    try {
      await query('TRUNCATE TABLE addresses CASCADE;');
    } catch (e) {}

    console.log('✅ PostgreSQL tables truncated successfully.');

    // 2. Clear Redis cache & GEO tracking
    console.log('\n[2/3] Connecting to Redis to remove active driver & ride keys...');
    await connectRedis();

    if (redisClient.isOpen) {
      const patterns = [
        'driver:*',
        'user:*',
        'ride:*',
        'dispatch:*',
        'otp:*'
      ];

      let totalDeleted = 0;
      for (const pattern of patterns) {
        const keys = await redisClient.keys(pattern);
        if (keys && keys.length > 0) {
          await redisClient.del(keys);
          totalDeleted += keys.length;
          console.log(`   - Cleared ${keys.length} keys matching "${pattern}"`);
        }
      }

      // Also specifically remove driver:locations geo set if not covered
      await redisClient.del('driver:locations');
      console.log(`✅ Redis keys cleared successfully (Total keys removed: ${totalDeleted}).`);         
      await redisClient.quit();
    } else {
      console.log('ℹ️ Redis not running or offline; skipped Redis key flush.');
    }

    // Clean up uploaded document and avatar files
    const fs = require('fs');
    const path = require('path');
    const uploadsDir = path.join(__dirname, '..', 'uploads');
    ['documents', 'avatars'].forEach((subDir) => {
      const target = path.join(uploadsDir, subDir);
      if (fs.existsSync(target)) {
        fs.readdirSync(target).forEach((file) => {
          if (file !== '.gitkeep') {
            try {
              fs.unlinkSync(path.join(target, file));
            } catch (_) {}
          }
        });
      }
    });
    console.log('✅ Uploaded test documents and avatars cleared.');

    // 3. Verify counts
    console.log('\n[3/3] Verifying remaining database records:');
    const userCount = await query('SELECT COUNT(*) FROM users;');
    const driverCount = await query('SELECT COUNT(*) FROM drivers;');
    const rideCount = await query('SELECT COUNT(*) FROM rides;');
    const subCount = await query('SELECT COUNT(*) FROM driver_subscriptions;');
    const auditCount = await query('SELECT COUNT(*) FROM admin_audit_logs;');

    console.log(`   - Total Users:         ${userCount.rows[0].count}`);
    console.log(`   - Total Drivers:       ${driverCount.rows[0].count}`);
    console.log(`   - Total Rides:         ${rideCount.rows[0].count}`);
    console.log(`   - Total Subscriptions: ${subCount.rows[0].count}`);
    console.log(`   - Total Audit Logs:    ${auditCount.rows[0].count}`);

    console.log('\n==================================================');
    console.log('🎉 ALL USERS AND DRIVERS HAVE BEEN COMPLETELY REMOVED.');
    console.log('   The system is now clean for fresh registrations.');
    console.log('   Tip: Run `npm run seed` if you want to re-insert default demo accounts.');
    console.log('==================================================\n');

    process.exit(0);
  } catch (error) {
    console.error('\n❌ Error during reset:', error);
    process.exit(1);
  }
}

resetAllUsersAndDrivers();
