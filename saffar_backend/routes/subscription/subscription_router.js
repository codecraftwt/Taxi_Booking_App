const express = require("express");
const driverSubscription = require("../../controllers/driver/driverSubscriptionController");
const { validateDriverToken } = require("../../middlewares/token_middleware");

const router = express.Router();

// Public / Driver: View available plans
router.get("/plans", driverSubscription.getPlans);

// Driver Subscription Endpoints (Authenticated)
router.post("/driver/create-order", validateDriverToken, driverSubscription.createOrder);
router.post("/driver/verify-payment", validateDriverToken, driverSubscription.verifyPayment);
router.get("/driver/status", validateDriverToken, driverSubscription.getStatus);
router.get("/driver/history", validateDriverToken, driverSubscription.getHistory);

module.exports = router;
