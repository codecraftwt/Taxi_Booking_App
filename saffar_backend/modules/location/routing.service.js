const axios = require("axios");
const { query } = require("../../database");

/**
 * Calculates Haversine distance in meters
 */
function haversineDistance(lat1, lon1, lat2, lon2) {
  const R = 6371000; // Earth radius in meters
  const dLat = ((lat2 - lat1) * Math.PI) / 180;
  const dLon = ((lon2 - lon1) * Math.PI) / 180;
  const a =
    Math.sin(dLat / 2) * Math.sin(dLat / 2) +
    Math.cos((lat1 * Math.PI) / 180) *
      Math.cos((lat2 * Math.PI) / 180) *
      Math.sin(dLon / 2) *
      Math.sin(dLon / 2);
  const c = 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
  return R * c;
}

/**
 * Generates synthetic intermediate road waypoints when external routing services are unreachable or offline
 */
function generateRoadWaypoints(startLat, startLon, endLat, endLon, numSegments = 12) {
  const points = [];
  points.push({ latitude: Number(startLat.toFixed(6)), longitude: Number(startLon.toFixed(6)) });

  const dLat = endLat - startLat;
  const dLon = endLon - startLon;

  // Perpendicular vector for realistic road curves
  const perpLat = -dLon * 0.08;
  const perpLon = dLat * 0.08;

  for (let i = 1; i < numSegments; i++) {
    const t = i / numSegments;
    // Cubic smooth interpolation with alternating curve
    const curve = Math.sin(t * Math.PI) * (i % 2 === 0 ? 1 : -0.7);
    const lat = startLat + t * dLat + curve * perpLat;
    const lon = startLon + t * dLon + curve * perpLon;
    points.push({
      latitude: Number(lat.toFixed(6)),
      longitude: Number(lon.toFixed(6)),
    });
  }

  points.push({ latitude: Number(endLat.toFixed(6)), longitude: Number(endLon.toFixed(6)) });
  return points;
}

/**
 * Calculate road route between origin and destination
 */
async function calculateRoute(originLat, originLon, destLat, destLon, vehicleCategory = "Auto") {
  const oLat = parseFloat(originLat);
  const oLon = parseFloat(originLon);
  const dLat = parseFloat(destLat);
  const dLon = parseFloat(destLon);

  if (isNaN(oLat) || isNaN(oLon) || isNaN(dLat) || isNaN(dLon)) {
    throw new Error("Invalid coordinate parameters for route calculation.");
  }

  const directDistance = haversineDistance(oLat, oLon, dLat, dLon);

  // Road detour multiplier (city road network is approx 1.25x straight line)
  let roadDistanceMeters = Math.round(directDistance * 1.28);
  if (roadDistanceMeters < 500) roadDistanceMeters = 500;

  // Road speeds in km/h based on distance (city vs highway) and vehicle type
  const isHighway = roadDistanceMeters >= 15000;
  const vCat = (vehicleCategory || "").toLowerCase();
  let avgSpeedKmh = isHighway ? 45.0 : 24.0;
  if (vCat.includes("bike")) {
    avgSpeedKmh = isHighway ? 50.0 : 32.0;
  } else if (vCat.includes("auto")) {
    avgSpeedKmh = isHighway ? 38.0 : 22.0;
  } else if (vCat.includes("sedan")) {
    avgSpeedKmh = isHighway ? 72.0 : 28.0;
  } else if (vCat.includes("car") || vCat.includes("cab") || vCat.includes("mini")) {
    avgSpeedKmh = isHighway ? 65.0 : 26.0;
  }

  let durationSeconds = Math.round((roadDistanceMeters / 1000 / avgSpeedKmh) * 3600);
  if (durationSeconds < 180) durationSeconds = 180; // Minimum 3 mins

  let points = [];
  let routeFoundFromApi = false;

  // 1. Attempt OSRM free routing service if online (with 3.5s timeout)
  try {
    const osrmUrl = `https://router.project-osrm.org/route/v1/driving/${oLon},${oLat};${dLon},${dLat}?overview=full&geometries=geojson`;
    const osrmRes = await axios.get(osrmUrl, { timeout: 3500 });
    if (osrmRes.data && osrmRes.data.routes && osrmRes.data.routes.length > 0) {
      const route = osrmRes.data.routes[0];
      roadDistanceMeters = Math.round(route.distance);
      let baseDuration = Math.round(route.duration);
      if (vCat.includes("bike")) {
        baseDuration = Math.round(baseDuration * 0.95);
      } else if (vCat.includes("auto")) {
        baseDuration = Math.round(baseDuration * 1.35); // Autos are slower on highways
      } else if (vCat.includes("sedan")) {
        baseDuration = Math.round(baseDuration * 0.90);
      }
      durationSeconds = baseDuration;
      const coords = route.geometry.coordinates; // [lon, lat]
      points = coords.map(([lon, lat]) => ({
        latitude: Number(lat.toFixed(6)),
        longitude: Number(lon.toFixed(6)),
      }));
      routeFoundFromApi = true;
    }
  } catch (_) {
    // Graceful fallback to offline road model
  }

  // 2. If external API failed or timed out, use synthetic smooth road-network model
  if (!routeFoundFromApi || points.length === 0) {
    const segments = Math.max(8, Math.min(24, Math.round(directDistance / 400)));
    points = generateRoadWaypoints(oLat, oLon, dLat, dLon, segments);
  }

  // Compute bounding box
  let minLat = oLat, maxLat = oLat, minLon = oLon, maxLon = oLon;
  for (const p of points) {
    if (p.latitude < minLat) minLat = p.latitude;
    if (p.latitude > maxLat) maxLat = p.latitude;
    if (p.longitude < minLon) minLon = p.longitude;
    if (p.longitude > maxLon) maxLon = p.longitude;
  }

  const distanceKm = Number((roadDistanceMeters / 1000).toFixed(2));
  const durationMins = Math.ceil(durationSeconds / 60);

  return {
    success: true,
    distance_meters: roadDistanceMeters,
    distance_km: distanceKm,
    duration_seconds: durationSeconds,
    duration_minutes: durationMins,
    duration_text: `${durationMins} mins`,
    points,
    bounds: {
      northeast: { latitude: maxLat, longitude: maxLon },
      southwest: { latitude: minLat, longitude: minLon },
    },
    source: routeFoundFromApi ? "osrm" : "internal_road_model",
  };
}

// In-memory cache for reverse geocoding (~110m bucket grid)
const reverseGeocodeCache = new Map();
const reverseGeocodeInFlight = new Map();

/**
 * Reverse geocode a latitude & longitude into a human-readable location
 */
async function reverseGeocode(latitude, longitude) {
  const lat = parseFloat(latitude);
  const lon = parseFloat(longitude);

  if (isNaN(lat) || isNaN(lon) || lat < -90 || lat > 90 || lon < -180 || lon > 180) {
    throw new Error("Invalid coordinate parameters for reverse geocoding.");
  }

  // 0. Check in-memory grid cache for instant response (< 1ms)
  const cacheKey = `${lat.toFixed(3)}_${lon.toFixed(3)}`;
  if (reverseGeocodeCache.has(cacheKey)) {
    const cached = reverseGeocodeCache.get(cacheKey);
    return { ...cached, latitude: lat, longitude: lon, source: "memory_cache" };
  }

  // Coalesce in-flight requests for the same grid key to prevent duplicate external calls
  if (reverseGeocodeInFlight.has(cacheKey)) {
    try {
      const res = await reverseGeocodeInFlight.get(cacheKey);
      return { ...res, latitude: lat, longitude: lon };
    } catch (_) {}
  }

  const task = (async () => {
    // 1. Try local database for closest matched address within 500 meters
    let closestAddress = null;
    try {
      const dbRes = await query(
        `SELECT place, street, state, country, pincode, lat, lon,
                (6371000 * acos(cos(radians($1)) * cos(radians(lat)) * cos(radians(lon) - radians($2)) + sin(radians($1)) * sin(radians(lat)))) AS dist
         FROM addresses
         WHERE lat IS NOT NULL AND lon IS NOT NULL
         ORDER BY dist ASC
         LIMIT 1;`,
        [lat, lon]
      );

      if (dbRes.rows.length > 0) {
        closestAddress = dbRes.rows[0];
        if (closestAddress.dist <= 500) {
          const match = closestAddress;
          return {
            success: true,
            address: `${match.place}, ${match.street}`,
            place: match.place,
            street: match.street,
            city: match.place || "Kolhapur",
            state: match.state || "Maharashtra",
            postal_code: match.pincode || "416001",
            latitude: lat,
            longitude: lon,
            source: "database",
          };
        }
      }
    } catch (_) {}

    // 2. Try Nominatim with bounded 1800ms timeout and compliant User-Agent
    try {
      const nomUrl = `https://nominatim.openstreetmap.org/reverse?format=jsonv2&lat=${lat}&lon=${lon}&zoom=18&addressdetails=1&accept-language=en`;
      const controller = new AbortController();
      const timeoutId = setTimeout(() => controller.abort(), 1800);

      const nomRes = await fetch(nomUrl, {
        signal: controller.signal,
        headers: {
          "User-Agent": "SaffarTaxiApp/1.0 (support@saffar.app; https://saffar.app)",
          "Accept": "application/json",
        },
      });
      clearTimeout(timeoutId);

      if (nomRes.ok) {
        const d = await nomRes.json();
        if (d && d.display_name) {
          const addr = d.address || {};
          const placeName = addr.road || addr.suburb || addr.neighbourhood || addr.amenity || addr.village || addr.town || addr.city || "Current Location";
          const cityName = addr.city || addr.town || addr.village || addr.county || "Kolhapur";
          const stateName = addr.state || "Maharashtra";
          const postcode = addr.postcode || "";

          return {
            success: true,
            address: d.display_name,
            place: placeName,
            street: addr.road ? `${addr.road}, ${addr.suburb || cityName}` : placeName,
            city: cityName,
            state: stateName,
            postal_code: postcode,
            latitude: lat,
            longitude: lon,
            source: "nominatim",
          };
        }
      }
    } catch (_) {}

    // 3. Fallback: Use closest known database locality if within 10km, otherwise clean coordinate descriptor
    const latStr = lat.toFixed(4);
    const lonStr = lon.toFixed(4);
    if (closestAddress && closestAddress.dist <= 10000) {
      return {
        success: true,
        address: `${closestAddress.place}, ${closestAddress.street}`,
        place: closestAddress.place,
        street: `Near ${closestAddress.street}`,
        city: closestAddress.place || "Kolhapur",
        state: closestAddress.state || "Maharashtra",
        postal_code: closestAddress.pincode || "416001",
        latitude: lat,
        longitude: lon,
        source: "database_proximity_fallback",
      };
    }

    return {
      success: true,
      address: `Location near ${latStr}, ${lonStr}`,
      place: `Pin (${latStr}, ${lonStr})`,
      street: `Location at ${latStr}, ${lonStr}`,
      city: "Kolhapur",
      state: "Maharashtra",
      postal_code: "416001",
      latitude: lat,
      longitude: lon,
      source: "coordinates_fallback",
    };
  })();

  reverseGeocodeInFlight.set(cacheKey, task);
  try {
    const result = await task;
    // Cache result in in-memory LRU map
    if (reverseGeocodeCache.size > 1500) {
      const oldestKey = reverseGeocodeCache.keys().next().value;
      reverseGeocodeCache.delete(oldestKey);
    }
    reverseGeocodeCache.set(cacheKey, result);
    return result;
  } finally {
    reverseGeocodeInFlight.delete(cacheKey);
  }
}

const googlePlaceDetailsCache = new Map();

/**
 * Searches Google Places Autocomplete API with location bias around userLat/userLon.
 * Automatically resolves coordinates via Google Place Details.
 */
async function searchGooglePlaces(queryText, limit = 8, userLat = null, userLon = null) {
  const apiKey = process.env.GOOGLE_MAPS_API_KEY || process.env.GOOGLE_PLACES_API_KEY;
  if (!apiKey || apiKey.trim().length === 0 || !queryText || queryText.trim().length === 0) {
    return [];
  }

  const q = queryText.trim();
  const uLat = userLat != null && !isNaN(parseFloat(userLat)) ? parseFloat(userLat) : 16.7050;
  const uLon = userLon != null && !isNaN(parseFloat(userLon)) ? parseFloat(userLon) : 74.2433;

  try {
    // 1. Google Places Autocomplete with 50 km bias
    const autocompleteUrl = `https://maps.googleapis.com/maps/api/place/autocomplete/json?input=${encodeURIComponent(q)}&location=${uLat},${uLon}&radius=50000&components=country:in&key=${apiKey}`;
    const autoRes = await fetch(autocompleteUrl, { signal: AbortSignal.timeout(4000) });
    if (!autoRes.ok) return [];
    const autoData = await autoRes.json();
    if (!autoData || !Array.isArray(autoData.predictions) || autoData.predictions.length === 0) {
      return [];
    }

    const predictions = autoData.predictions.slice(0, limit);
    const results = [];

    // 2. Fetch coordinates for predictions (parallel with cache)
    const detailPromises = predictions.map(async (pred) => {
      const placeId = pred.place_id;
      let loc = googlePlaceDetailsCache.get(placeId);

      if (!loc) {
        try {
          const detailUrl = `https://maps.googleapis.com/maps/api/place/details/json?place_id=${placeId}&fields=geometry/location,name,formatted_address,types&key=${apiKey}`;
          const dRes = await fetch(detailUrl, { signal: AbortSignal.timeout(3500) });
          if (dRes.ok) {
            const dData = await dRes.json();
            if (dData.result && dData.result.geometry && dData.result.geometry.location) {
              loc = {
                lat: dData.result.geometry.location.lat,
                lon: dData.result.geometry.location.lng,
                types: dData.result.types || [],
              };
              googlePlaceDetailsCache.set(placeId, loc);
            }
          }
        } catch (_) {}
      }

      if (loc && loc.lat != null && loc.lon != null) {
        const placeLat = Number(loc.lat.toFixed(6));
        const placeLon = Number(loc.lon.toFixed(6));
        const directMeters = haversineDistance(uLat, uLon, placeLat, placeLon);
        const roadKm = (directMeters * 1.25) / 1000.0;
        const distanceKmText = roadKm < 1.0 ? `${Math.round(roadKm * 1000)} m` : `${roadKm.toFixed(1)} km`;
        const durationMinsNum = Math.max(3, Math.round(roadKm * 2.5));

        const mainText = pred.structured_formatting?.main_text || pred.description.split(",")[0];
        const secondaryText = pred.structured_formatting?.secondary_text || pred.description;

        // Categorize icon
        let typeCategory = "popular";
        const typesStr = (loc.types || pred.types || []).join(" ").toLowerCase();
        if (typesStr.includes("bus_station") || typesStr.includes("transit_station") || typesStr.includes("bus_stop")) typeCategory = "bus";
        else if (typesStr.includes("subway") || typesStr.includes("train_station") || typesStr.includes("transit")) typeCategory = "metro";
        else if (typesStr.includes("airport")) typeCategory = "airport";
        else if (typesStr.includes("hospital") || typesStr.includes("doctor") || typesStr.includes("pharmacy")) typeCategory = "hospital";
        else if (typesStr.includes("shopping_mall") || typesStr.includes("store") || typesStr.includes("supermarket")) typeCategory = "mall";
        else if (typesStr.includes("school") || typesStr.includes("university")) typeCategory = "school";
        else if (typesStr.includes("lodging") || typesStr.includes("hotel")) typeCategory = "hotel";
        else if (typesStr.includes("park")) typeCategory = "park";

        return {
          id: `g_place_${placeId}`,
          place: mainText,
          street: secondaryText,
          type: typeCategory,
          distance_km: distanceKmText,
          duration_mins: durationMinsNum,
          lat: placeLat,
          lon: placeLon,
          source: "google",
        };
      }
      return null;
    });

    const resolved = await Promise.all(detailPromises);
    for (const item of resolved) {
      if (item) results.push(item);
    }
    return results;
  } catch (err) {
    console.warn("[GooglePlaces] Search error:", err.message);
    return [];
  }
}

/**
 * Forward geocode a human-entered query into places with GPS coordinates
 * Uses Google Places API (if configured) + Photon (OSM) + Nominatim OSM
 */
async function forwardGeocode(queryText, limit = 8, userLat = null, userLon = null) {
  if (!queryText || queryText.trim().length === 0) return [];
  const q = queryText.trim();
  const results = [];
  const seen = new Set();

  const uLat = userLat != null ? parseFloat(userLat) : null;
  const uLon = userLon != null ? parseFloat(userLon) : null;

  // 1. Primary: Google Places API (if API Key is provided)
  const googleApiKey = process.env.GOOGLE_MAPS_API_KEY || process.env.GOOGLE_PLACES_API_KEY;
  if (googleApiKey && googleApiKey.trim().length > 0) {
    try {
      const googleResults = await searchGooglePlaces(q, limit, uLat, uLon);
      if (googleResults.length > 0) {
        return googleResults;
      }
    } catch (gErr) {
      console.warn("[forwardGeocode] Google Places fallback:", gErr.message);
    }
  }

  // 2. Fallback: Photon (Komoot OSM geocoder - fast fuzzy search with typo tolerance and location bias)
  try {
    let photonUrl = `https://photon.komoot.io/api/?q=${encodeURIComponent(q)}&limit=${limit}`;
    if (uLat != null && uLon != null && !isNaN(uLat) && !isNaN(uLon)) {
      photonUrl += `&lat=${uLat}&lon=${uLon}`;
    }
    const res = await fetch(photonUrl, { signal: AbortSignal.timeout(3000) });
    if (res.ok) {
      const data = await res.json();
      if (data && data.features) {
        for (const f of data.features) {
          const props = f.properties || {};
          const coords = f.geometry?.coordinates; // [lon, lat]
          if (coords && coords.length >= 2) {
            const name = props.name || props.street || q;
            const subtitleParts = [
              props.street,
              props.district || props.suburb,
              props.city || props.town,
              props.state,
            ].filter(Boolean);
            const subtitle = subtitleParts.join(", ") || props.country || "India";
            const placeLat = Number(coords[1].toFixed(6));
            const placeLon = Number(coords[0].toFixed(6));
            const dedupeKey = `${name}_${placeLat.toFixed(3)}_${placeLon.toFixed(3)}`.toLowerCase();

            let distanceKmText = "4.5 km";
            let durationMinsNum = 15;
            if (uLat != null && uLon != null && !isNaN(uLat) && !isNaN(uLon)) {
              const directMeters = haversineDistance(uLat, uLon, placeLat, placeLon);
              const roadKm = (directMeters * 1.25) / 1000.0;
              distanceKmText = roadKm < 1.0 ? `${Math.round(roadKm * 1000)} m` : `${roadKm.toFixed(1)} km`;
              durationMinsNum = Math.max(3, Math.round(roadKm * 2.5));
            }

            let typeCategory = "popular";
            const valStr = (props.osm_value || props.type || "").toLowerCase();
            const nameStr = (name || "").toLowerCase();
            if (valStr.includes("bus") || nameStr.includes("bus stand") || nameStr.includes("bus stop") || nameStr.includes("bus station")) {
              typeCategory = "bus";
            } else if (valStr.includes("train") || valStr.includes("rail") || valStr.includes("station") || valStr.includes("metro") || nameStr.includes("railway")) {
              typeCategory = "metro";
            } else if (valStr.includes("air") || valStr.includes("aerodrome") || nameStr.includes("airport")) {
              typeCategory = "airport";
            } else if (valStr.includes("hospital") || valStr.includes("clinic") || nameStr.includes("hospital")) {
              typeCategory = "hospital";
            } else if (valStr.includes("mall") || valStr.includes("market") || valStr.includes("supermarket") || nameStr.includes("mall")) {
              typeCategory = "mall";
            } else if (valStr.includes("school") || valStr.includes("college") || valStr.includes("university")) {
              typeCategory = "school";
            } else if (valStr.includes("hotel") || valStr.includes("lodge")) {
              typeCategory = "hotel";
            } else if (valStr.includes("park") || valStr.includes("garden") || nameStr.includes("lake")) {
              typeCategory = "park";
            }

            if (!seen.has(dedupeKey)) {
              seen.add(dedupeKey);
              results.push({
                id: `geo_p_${props.osm_id || Math.random().toString(36).substring(2, 9)}`,
                place: name,
                street: subtitle,
                type: typeCategory,
                distance_km: distanceKmText,
                duration_mins: durationMinsNum,
                lat: placeLat,
                lon: placeLon,
                source: "photon",
              });
            }
          }
        }
      }
    }
  } catch (_) {}

  // 2. Supplementary: Nominatim OSM search (with India country bias)
  if (results.length < limit) {
    try {
      const nomUrl = `https://nominatim.openstreetmap.org/search?q=${encodeURIComponent(q)}&format=json&addressdetails=1&limit=${limit}&countrycodes=in`;
      const res = await fetch(nomUrl, {
        headers: { "User-Agent": "SaffarTaxiApp/1.0.0 (contact@saffar.app)" },
        signal: AbortSignal.timeout(3000),
      });
      if (res.ok) {
        const data = await res.json();
        if (Array.isArray(data)) {
          for (const item of data) {
            const lat = parseFloat(item.lat);
            const lon = parseFloat(item.lon);
            const addr = item.address || {};
            const mainName = item.name || addr.road || addr.suburb || addr.city || addr.town || q;
            const dedupeKey = `${mainName}_${lat.toFixed(3)}_${lon.toFixed(3)}`.toLowerCase();

            let distanceKmText = "5.0 km";
            let durationMinsNum = 16;
            if (uLat != null && uLon != null && !isNaN(uLat) && !isNaN(uLon)) {
              const directMeters = haversineDistance(uLat, uLon, lat, lon);
              const roadKm = (directMeters * 1.25) / 1000.0;
              distanceKmText = roadKm < 1.0 ? `${Math.round(roadKm * 1000)} m` : `${roadKm.toFixed(1)} km`;
              durationMinsNum = Math.max(3, Math.round(roadKm * 2.5));
            }

            if (!seen.has(dedupeKey)) {
              seen.add(dedupeKey);
              results.push({
                id: `geo_n_${item.osm_id || Math.random().toString(36).substring(2, 9)}`,
                place: mainName,
                street: item.display_name,
                type: item.type || "popular",
                distance_km: distanceKmText,
                duration_mins: durationMinsNum,
                lat: Number(lat.toFixed(6)),
                lon: Number(lon.toFixed(6)),
                source: "nominatim",
              });
            }
          }
        }
      }
    } catch (_) {}
  }

  return results;
}

module.exports = {
  haversineDistance,
  generateRoadWaypoints,
  calculateRoute,
  reverseGeocode,
  forwardGeocode,
  searchGooglePlaces,
};

