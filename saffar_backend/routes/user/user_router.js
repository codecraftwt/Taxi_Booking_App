const express = require("express");
const { 
  getUserInfo, 
  updateUserInfo, 
  createSupportTicket,
  addMoneyToWallet,
  getSavedPlaces,
  addSavedPlace,
  updateSavedPlace,
  deleteSavedPlace,
} = require("../../controllers/userController");
const { getPreviousRidesOfUser } = require("../../controllers/rideController");
const { validateUserToken } = require("../../middlewares/token_middleware");

const router = express.Router();

router.get("/", validateUserToken, getUserInfo);
router.get("/rides", validateUserToken, getPreviousRidesOfUser);
router.get("/previous_rides", validateUserToken, getPreviousRidesOfUser);
router.patch("/", validateUserToken, updateUserInfo);
router.post("/wallet/add", validateUserToken, addMoneyToWallet);
router.get("/saved_places", validateUserToken, getSavedPlaces);
router.post("/saved_places", validateUserToken, addSavedPlace);
router.put("/saved_places/:id", validateUserToken, updateSavedPlace);
router.delete("/saved_places/:id", validateUserToken, deleteSavedPlace);
router.post("/support_ticket", validateUserToken, createSupportTicket);

module.exports = router;
