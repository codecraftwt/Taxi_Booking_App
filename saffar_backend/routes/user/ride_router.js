const express = require("express");
const {
  getPreviousRidesOfUser,
  addRideAndRideAddresses,
  cancelRide,
  getPriceInfoAndCalculateRidePrice,
  findRideDriver,
  getRideOptions,
  rebookRide,
  rateRideDriver,
  getRideReviewDetails,
  searchPlaces,
  getSavedAndRecentPlaces,
  getUserRideOtp,
  regenerateRideOtp,
  getTripReceipt,
  updateDriverRideLocation,
  getRideStatus,
  getNearbyVehicleAvailability,
  getActiveRideForUser,
  getRouteBetweenPoints,
  reverseGeocodeLocation,
} = require("../../controllers/rideController");
const {
  acceptRideRequest,
  rejectRideRequest,
  markDriverArrived,
  verifyRideStartOtp,
} = require("../../controllers/rideRequestController");
const { completeRide } = require("../../controllers/driverController");
const { validateBearerToken, validateDriverToken } = require("../../middlewares/token_middleware");

const router = express.Router();

// Canonical and REST aliases (Requirement 15)
router.post("/book", validateBearerToken, addRideAndRideAddresses);
router.post("/add_ride", validateBearerToken, addRideAndRideAddresses);
router.get("/active", validateBearerToken, getActiveRideForUser);
router.get("/active_ride", validateBearerToken, getActiveRideForUser);
router.get("/route", validateBearerToken, getRouteBetweenPoints);
router.get("/geocode/reverse", (req, res, next) => {
  if (req.headers.authorization) {
    return validateBearerToken(req, res, next);
  }
  return next();
}, reverseGeocodeLocation);
router.get("/nearby_availability", validateBearerToken, getNearbyVehicleAvailability);
router.get("/nearby_categories", validateBearerToken, getNearbyVehicleAvailability);
router.get("/previous_rides", validateBearerToken, getPreviousRidesOfUser);
router.get("/search_places", (req, res, next) => {
  if (req.headers.authorization) {
    return validateBearerToken(req, res, next);
  }
  return next();
}, searchPlaces);
router.get("/saved_places", (req, res, next) => {
  if (req.headers.authorization) {
    return validateBearerToken(req, res, next);
  }
  return next();
}, getSavedAndRecentPlaces);
router.get("/total_price", validateBearerToken, getPriceInfoAndCalculateRidePrice);
router.get("/find_ride_driver", validateBearerToken, findRideDriver);
router.get("/ride_options", validateBearerToken, getRideOptions);
router.post("/ride_options", validateBearerToken, getRideOptions);
router.post("/rebook", validateBearerToken, rebookRide);
router.post("/rate_driver", validateBearerToken, rateRideDriver);
router.get("/review_details", validateBearerToken, getRideReviewDetails);
router.post("/cancel", validateBearerToken, cancelRide);

// Dynamic /:rideId parameterized endpoints
router.get("/:rideId/otp", validateBearerToken, getUserRideOtp);
router.post("/:rideId/resend-otp", validateBearerToken, regenerateRideOtp);
router.post("/:rideId/regenerate-otp", validateBearerToken, regenerateRideOtp);
router.get("/:rideId/receipt", validateBearerToken, getTripReceipt);
router.get("/:rideId/status", validateBearerToken, getRideStatus);
router.post("/:rideId/cancel", validateBearerToken, cancelRide);

// Driver actions routed via /api/rides/:rideId/... (Requirement 15 & Phase 8)
router.post("/:rideId/accept", validateDriverToken, acceptRideRequest);
router.post("/:rideId/reject", validateDriverToken, rejectRideRequest);
router.post("/:rideId/arrived", validateDriverToken, markDriverArrived);
router.post("/:rideId/arrive", validateDriverToken, markDriverArrived);
router.post("/:rideId/start", validateDriverToken, verifyRideStartOtp);
router.post("/:rideId/verify-otp", validateDriverToken, verifyRideStartOtp);
router.post("/:rideId/verify_otp_start", validateDriverToken, verifyRideStartOtp);
router.post("/:rideId/location", validateDriverToken, updateDriverRideLocation);
router.post("/:rideId/complete", validateDriverToken, completeRide);

// Catch-all GET for /:rideId must be last
router.get("/:rideId", validateBearerToken, getRideStatus);

module.exports = router;

