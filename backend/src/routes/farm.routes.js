const express = require('express');

const authenticateToken = require('../middleware/auth.middleware');
const User = require('../models/User');
const { buildForecast, farmData, isNumber, resolveLocation, validBoundary } = require('../services/farm');

const router = express.Router();

function sendError(res, status, message) {
  return res.status(status).json({ success: false, message });
}

function validateFarm(body) {
  if (!isNumber(body?.latitude) || body.latitude < -90 || body.latitude > 90) return 'latitude must be between -90 and 90.';
  if (!isNumber(body.longitude) || body.longitude < -180 || body.longitude > 180) return 'longitude must be between -180 and 180.';
  if (body.areaAcres != null && (!isNumber(body.areaAcres) || body.areaAcres <= 0 || body.areaAcres > 100000)) return 'areaAcres must be a positive number.';
  if (body.name != null && (typeof body.name !== 'string' || body.name.length > 80)) return 'name must be text up to 80 characters.';
  if (body.plantedAt != null && Number.isNaN(Date.parse(body.plantedAt))) return 'plantedAt must be a date.';
  if (body.boundary != null && !validBoundary(body.boundary)) return 'boundary must be 3 to 500 [latitude, longitude] points.';
  return null;
}

router.get('/', authenticateToken, async (req, res) => {
  try {
    const user = await User.findById(req.user._id).select('farm').lean();
    return res.json({ success: true, data: farmData(user?.farm) });
  } catch (error) {
    console.error('Farm lookup error:', error.message);
    return sendError(res, 500, 'Could not load the farm profile.');
  }
});

router.put('/', authenticateToken, async (req, res) => {
  const validationError = validateFarm(req.body);
  if (validationError) return sendError(res, 400, validationError);
  try {
    const farm = {
      name: req.body.name?.trim() || undefined,
      latitude: req.body.latitude,
      longitude: req.body.longitude,
      areaAcres: req.body.areaAcres ?? undefined,
      crop: 'tomato', // the disease model covers tomato only
      plantedAt: req.body.plantedAt ? new Date(req.body.plantedAt) : undefined,
      boundary: req.body.boundary ?? undefined,
    };
    const user = await User.findByIdAndUpdate(req.user._id, { farm }, { returnDocument: 'after' }).select('farm').lean();
    return res.json({ success: true, data: farmData(user.farm) });
  } catch (error) {
    console.error('Farm update error:', error.message);
    return sendError(res, 500, 'Could not save the farm profile.');
  }
});

router.get('/forecast', authenticateToken, async (req, res) => {
  try {
    return res.json({ success: true, data: await buildForecast(await resolveLocation(req)) });
  } catch (error) {
    console.error('Forecast error:', error.message);
    return sendError(res, 502, 'The weather forecast is unavailable right now. Try again shortly.');
  }
});

module.exports = router;
