const { redisClient, connectRedis } = require("../config/redis");
const { query } = require("../database");

const LOCATION_KEY = "drivers:locations";
const LAST_SEEN_KEY = "drivers:last_seen";
const STALE_THRESHOLD_MS = 3600000; // 1 hour threshold for stale detection

async function ensureRedis() {
  if (!redisClient.isOpen) {
    await connectRedis();
  }
}

/**
 * Validates GPS coordinates
 */
function validateCoordinates(latitude, longitude) {
  if (
    !Number.isFinite(latitude) ||
    !Number.isFinite(longitude) ||
    latitude < -90 ||
    latitude > 90 ||
    longitude < -180 ||
    longitude > 180
  ) {
    throw new Error("Invalid GPS coordinates");
  }
}

/**
 * Updates driver live location, GEO index, location hash with TTL, and last_seen score
 */
async function updateDriverLocation({
  driverId,
  latitude,
  longitude,
  accuracy = 5.0,
  speed = 0.0,
  heading = 0.0,
  category = null,
}) {
  validateCoordinates(latitude, longitude);
  await ensureRedis();

  const now = Date.now();
  const driverKey = `driver:location:${driverId}`;

  // Resolve category for category-segregated GEO index
  let resolvedCat = category;
  if (!resolvedCat) {
    try {
      const cachedCat = await redisClient.hGet(driverKey, "category");
      if (cachedCat) {
        resolvedCat = cachedCat;
      } else {
        const vRes = await query(
          "SELECT category FROM driver_vehicles WHERE driver_id = $1 AND is_active = true LIMIT 1",
          [driverId]
        );
        resolvedCat = vRes.rows[0]?.category || "Auto";
      }
    } catch (_) {
      resolvedCat = "Auto";
    }
  }
  const normCat = resolvedCat.toLowerCase();

  // 1. Update Global GEO index (member: driver:<id>) for nearbyDriverService
  await redisClient.sendCommand([
    "GEOADD",
    LOCATION_KEY,
    String(longitude),
    String(latitude),
    `driver:${driverId}`,
  ]);

  // 2. Update Category-specific GEO index (member: <id>) for matching engine / redisService
  try {
    await redisClient.sendCommand([
      "GEOADD",
      `drivers:geo:${normCat}`,
      String(longitude),
      String(latitude),
      String(driverId),
    ]);
  } catch (geoErr) {
    console.warn(`[REDIS GEOADD drivers:geo:${normCat} error]`, geoErr.message);
  }

  // 3. Store unified location hash with 60-second TTL
  await redisClient.hSet(driverKey, {
    driverId: String(driverId),
    latitude: String(latitude),
    longitude: String(longitude),
    accuracy: String(accuracy ?? 0),
    speed: String(speed ?? 0),
    heading: String(heading ?? 0),
    category: String(resolvedCat),
    updatedAt: String(now),
  });
  await redisClient.expire(driverKey, 60);

  // 4. Store matching engine format location hash with 60-second TTL
  await redisClient.hSet(`driver:${driverId}:location`, {
    lat: String(latitude),
    lon: String(longitude),
    heading: String(heading ?? 0),
    speed: String(speed ?? 0),
    category: String(resolvedCat),
    updatedAt: String(now),
  });
  await redisClient.expire(`driver:${driverId}:location`, 60);

  // 5. Maintain last-seen timestamp in sorted set
  await redisClient.zAdd(LAST_SEEN_KEY, {
    score: now,
    value: `driver:${driverId}`,
  });

  // 6. Synchronize coordinates and fresh timestamp in PostgreSQL
  try {
    await query(
      `UPDATE drivers 
       SET current_lat = $1, current_lng = $2, heading = $3, speed = $4, last_location_updated_at = NOW()
       WHERE id = $5`,
      [latitude, longitude, heading, speed, driverId]
    );
  } catch (dbErr) {
    console.warn("[UPDATE DRIVER LOC DB SYNC WARN]", dbErr.message);
  }

  return {
    success: true,
    updatedAt: now,
    category: resolvedCat,
  };
}

/**
 * Marks driver as ONLINE in Redis & PostgreSQL:
 * - Checks account approval and active vehicle verification
 * - SET driver:status:<id> online
 * - Sets driver_availability.state = 'ONLINE_AVAILABLE'
 * - Optionally seeds GEO index & location hash if coordinates provided
 */
async function setDriverOnline(driverId, location = null, category = null) {
  await ensureRedis();

  // 1. Invariant: Check driver verification status in DB
  const dRes = await query(
    "SELECT verification_status, active, current_lat, current_lng, heading, speed FROM drivers WHERE id = $1",
    [driverId]
  );
  if (dRes.rows.length === 0) {
    throw new Error("Driver account not found.");
  }
  const driverRow = dRes.rows[0];
  const driverStatus = (driverRow.verification_status || "pending").toLowerCase();
  if (driverStatus !== "approved") {
    throw new Error(`Cannot go online. Driver verification status is '${driverRow.verification_status}'. Super Admin approval required.`);
  }
  if (driverStatus === "suspended" || driverStatus === "rejected") {
    throw new Error("Cannot go online. Driver account is currently suspended.");
  }

  // 2. Invariant: Check active approved vehicle
  const vRes = await query(
    "SELECT id, category, model, verification_status FROM driver_vehicles WHERE driver_id = $1 AND is_active = true LIMIT 1",
    [driverId]
  );
  if (vRes.rows.length === 0) {
    throw new Error("Cannot go online: No active vehicle found. Please add or select an active vehicle.");
  }
  const activeVehicle = vRes.rows[0];
  if ((activeVehicle.verification_status || "").toLowerCase() !== "approved") {
    throw new Error(`Cannot go online: Active vehicle (${activeVehicle.model}) is pending approval.`);
  }

  // 3. Invariant: Check active valid subscription
  const subRes = await query(
    `SELECT id, plan_name, end_date FROM driver_subscriptions 
     WHERE driver_id = $1 AND status = 'active' AND end_date > NOW() 
     ORDER BY end_date DESC LIMIT 1`,
    [driverId]
  );
  if (subRes.rows.length === 0) {
    throw new Error("Cannot go online: Valid active driver subscription required. Please choose or renew your subscription plan.");
  }

  const resolvedCat = category || activeVehicle.category || "Auto";

  // 4. Update PostgreSQL
  await query(
    `UPDATE drivers 
     SET is_online = true, active = true, last_location_updated_at = NOW() 
     WHERE id = $1`,
    [driverId]
  );
  await query(
    `INSERT INTO driver_availability (driver_id, state, last_state_change, updated_at)
     VALUES ($1, 'ONLINE_AVAILABLE', NOW(), NOW())
     ON CONFLICT (driver_id) DO UPDATE SET 
       state = 'ONLINE_AVAILABLE',
       last_state_change = NOW(),
       updated_at = NOW();`,
    [driverId]
  );

  // 4. Update Redis
  const statusKey = `driver:status:${driverId}`;
  await redisClient.set(statusKey, "online");
  await redisClient.hSet(`driver:${driverId}:avail`, {
    state: "ONLINE_AVAILABLE",
    currentRideId: "",
    updatedAt: String(Date.now()),
  });

  // Resolve location: use provided location, or fallback to driver's stored DB coordinates
  let locToUse = location;
  if (!locToUse || isNaN(locToUse.latitude) || isNaN(locToUse.longitude)) {
    if (driverRow.current_lat != null && driverRow.current_lng != null) {
      locToUse = {
        latitude: Number(driverRow.current_lat),
        longitude: Number(driverRow.current_lng),
        heading: Number(driverRow.heading || 0),
        speed: Number(driverRow.speed || 0),
      };
    }
  }

  if (
    locToUse &&
    locToUse.latitude !== undefined &&
    locToUse.longitude !== undefined &&
    !isNaN(locToUse.latitude) &&
    !isNaN(locToUse.longitude)
  ) {
    await updateDriverLocation({
      driverId,
      latitude: Number(locToUse.latitude),
      longitude: Number(locToUse.longitude),
      accuracy: Number(locToUse.accuracy ?? 5),
      speed: Number(locToUse.speed ?? 0),
      heading: Number(locToUse.heading ?? 0),
      category: resolvedCat,
    });
  }

  return {
    success: true,
    driverId,
    status: "online",
    category: resolvedCat,
  };
}

/**
 * Marks driver as OFFLINE in Redis & PostgreSQL:
 * 1. SET driver:status:<id> offline
 * 2. ZREM drivers:locations driver:<id>
 * 3. ZREM drivers:geo:<category> <id>
 * 4. DEL driver:location:<id>
 * 5. ZREM drivers:last_seen driver:<id>
 * 6. UPDATE drivers SET is_online = false, driver_availability state = 'OFFLINE'
 */
async function setDriverOffline(driverId) {
  await ensureRedis();

  // Guard: Cannot go offline while on an active trip
  const onTrip = await isDriverOnActiveTrip(driverId);
  if (onTrip) {
    throw new Error("Cannot go offline while on an active ride. Please complete or cancel your trip first.");
  }

  // Fetch category for category GEO index cleanup
  let normCat = "auto";
  try {
    const vRes = await query("SELECT category FROM driver_vehicles WHERE driver_id = $1 AND is_active = true LIMIT 1", [driverId]);
    if (vRes.rows.length > 0 && vRes.rows[0].category) {
      normCat = vRes.rows[0].category.toLowerCase();
    }
  } catch (_) {}

  const statusKey = `driver:status:${driverId}`;
  const driverKey = `driver:location:${driverId}`;
  const member = `driver:${driverId}`;

  await Promise.all([
    redisClient.set(statusKey, "offline"),
    redisClient.hSet(`driver:${driverId}:avail`, {
      state: "OFFLINE",
      currentRideId: "",
      updatedAt: String(Date.now()),
    }),
    redisClient.sendCommand(["ZREM", LOCATION_KEY, member]),
    redisClient.sendCommand(["ZREM", `drivers:geo:${normCat}`, String(driverId)]),
    redisClient.del(driverKey),
    redisClient.del(`driver:${driverId}:location`),
    redisClient.sendCommand(["ZREM", LAST_SEEN_KEY, member]),
  ]);

  // Update PostgreSQL (keeping active = true)
  await query("UPDATE drivers SET is_online = false WHERE id = $1", [driverId]);
  await query(
    `INSERT INTO driver_availability (driver_id, state, last_state_change, updated_at)
     VALUES ($1, 'OFFLINE', (NOW() AT TIME ZONE 'UTC'), (NOW() AT TIME ZONE 'UTC'))
     ON CONFLICT (driver_id) DO UPDATE SET 
       state = 'OFFLINE',
       last_state_change = (NOW() AT TIME ZONE 'UTC'),
       updated_at = (NOW() AT TIME ZONE 'UTC');`,
    [driverId]
  );

  return {
    success: true,
    driverId,
    status: "offline",
  };
}

/**
 * Gets the current Redis status for a driver ('online', 'offline', 'busy', etc.)
 */
async function getDriverStatus(driverId) {
  await ensureRedis();
  const statusKey = `driver:status:${driverId}`;
  const status = await redisClient.get(statusKey);
  return status || "offline";
}

/**
 * Checks whether a driver has an active ride in progress in PostgreSQL
 */
async function isDriverOnActiveTrip(driverId) {
  try {
    const activeCheck = await query(
      `SELECT id FROM rides 
       WHERE driver_id = $1 
         AND end_time IS NULL 
         AND cancelled = false 
         AND status IN ('accepted', 'reaching_pickup', 'arrived', 'in_progress', 'started')
       LIMIT 1;`,
      [driverId]
    );
    return activeCheck.rows.length > 0;
  } catch (err) {
    console.warn("[CHECK ACTIVE TRIP ERROR]", err.message);
    return false;
  }
}

/**
 * Periodic cleanup of stale drivers who disconnected without sending offline event:
 * - Identifies drivers whose last_seen timestamp > maxAgeMs
 * - CRITICAL: Checks if driver has an active trip. If yes, DO NOT mark available or cancel trip.
 * - If driver has no active trip, safely cleans up GEO index, Redis status, and PostgreSQL availability.
 */
async function cleanupStaleDrivers(maxAgeMs = STALE_THRESHOLD_MS) {
  if (!redisClient.isOpen) return [];
  try {
    const cutoff = Date.now() - maxAgeMs;

    // Find all driver members whose last_seen score <= cutoff
    const staleMembers = await redisClient.sendCommand([
      "ZRANGEBYSCORE",
      LAST_SEEN_KEY,
      "-inf",
      String(cutoff),
    ]);

    if (!staleMembers || staleMembers.length === 0) {
      return [];
    }

    const cleanedDrivers = [];

    for (const member of staleMembers) {
      const driverId = member.replace("driver:", "");

      // 1. Check if driver is on an active trip
      const onTrip = await isDriverOnActiveTrip(driverId);
      if (onTrip) {
        // Driver is currently driving a passenger!
        // Do NOT make available for new rides, remove only from GEO dispatch search pool
        await redisClient.sendCommand(["ZREM", LOCATION_KEY, member]);
        continue;
      }

      // Check if driver explicitly kept is_online = true in database
      const dCheck = await query("SELECT is_online FROM drivers WHERE id = $1", [driverId]);
      if (dCheck.rows.length > 0 && dCheck.rows[0].is_online) {
        // Driver is intentionally online waiting for rides - do not kick them offline!
        continue;
      }

      // 2. Driver has no active trip and is stale -> mark offline cleanly in Redis and PostgreSQL
      await setDriverOffline(driverId);
      cleanedDrivers.push(driverId);
    }

    if (cleanedDrivers.length > 0) {
      console.log(`[REDIS CLEANUP] Cleaned up ${cleanedDrivers.length} stale drivers:`, cleanedDrivers);
    }

    return cleanedDrivers;
  } catch (err) {
    console.warn("[CLEANUP STALE DRIVERS ERROR]", err.message);
    return [];
  }
}

/**
 * Starts a background interval worker to automatically clean up stale drivers
 */
let cleanupIntervalTimer = null;
function startStaleDriverCleanupWorker(intervalMs = 15000, maxAgeMs = STALE_THRESHOLD_MS) {
  if (cleanupIntervalTimer) return;
  cleanupIntervalTimer = setInterval(async () => {
    try {
      await cleanupStaleDrivers(maxAgeMs);
    } catch (err) {
      console.warn("[STALE WORKER TICK ERROR]", err.message);
    }
  }, intervalMs);
  if (cleanupIntervalTimer.unref) cleanupIntervalTimer.unref();
  console.log(`[REDIS WORKER] Stale driver cleanup worker started (interval: ${intervalMs}ms, threshold: ${maxAgeMs}ms)`);
}

/**
 * Concurrency Lock: Prevents two drivers from accepting the same ride simultaneously.
 * SET ride:lock:<rideId> driver:<driverId> NX EX <ttlSeconds>
 */
async function acquireRideLock(rideId, driverId, ttlSeconds = 15) {
  await ensureRedis();
  const lockKey = `ride:lock:${rideId}`;
  const lockVal = `driver:${driverId}`;
  try {
    const res = await redisClient.set(lockKey, lockVal, {
      NX: true,
      EX: ttlSeconds,
    });
    return res === "OK";
  } catch (err) {
    console.warn("[REDIS LOCK ERROR]", err.message);
    // If Redis is temporarily offline, allow DB transactional lock (SELECT FOR UPDATE) to guard
    return true;
  }
}

async function releaseRideLock(rideId) {
  await ensureRedis();
  const lockKey = `ride:lock:${rideId}`;
  try {
    await redisClient.del(lockKey);
  } catch (err) {
    console.warn("[REDIS UNLOCK ERROR]", err.message);
  }
}

module.exports = {
  updateDriverLocation,
  setDriverOnline,
  setDriverOffline,
  getDriverStatus,
  cleanupStaleDrivers,
  startStaleDriverCleanupWorker,
  isDriverOnActiveTrip,
  acquireRideLock,
  releaseRideLock,
  LOCATION_KEY,
  LAST_SEEN_KEY,
};
