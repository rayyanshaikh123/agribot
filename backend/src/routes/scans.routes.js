const express = require('express');

const authenticateToken = require('../middleware/auth.middleware');
const rateLimit = require('../middleware/rate-limit.middleware');
const Detection = require('../models/Detection');
const { detectionData, locationData, validateDetection } = require('../services/detections');
const { DetectorUnavailableError, detect } = require('../services/leaf-detector');

const router = express.Router();
// Server-side inference is CPU work; keep it to a sensible pace per IP.
const detectLimiter = rateLimit({ windowMs: 60 * 1000, max: 20, message: 'Too many scans at once. Please wait a moment.' });

function sendError(res, status, message) {
  return res.status(status).json({ success: false, message });
}

// Photo in, diagnosis out. Used by the web app; the phone app detects on-device.
router.post(
  '/detect',
  authenticateToken,
  detectLimiter,
  express.raw({ type: ['image/jpeg', 'image/png', 'image/webp'], limit: '8mb' }),
  async (req, res) => {
    if (!Buffer.isBuffer(req.body) || !req.body.length) return sendError(res, 400, 'Send a JPEG, PNG or WebP image as the request body.');
    try {
      return res.json({ success: true, data: await detect(req.body) });
    } catch (error) {
      if (error instanceof DetectorUnavailableError) return sendError(res, 503, error.message);
      if (error.message === 'The file is not a readable image.') return sendError(res, 400, error.message);
      console.error('Leaf detection error:', error.message);
      return sendError(res, 500, 'Could not analyse the photo.');
    }
  },
);

// Saves a phone scan (with its annotated photo) to the farmer's own history.
router.post('/', authenticateToken, async (req, res) => {
  const validationError = validateDetection(req.body);
  if (validationError) return sendError(res, 400, validationError);
  try {
    const detection = await Detection.create({
      summary: req.body.summary,
      detections: req.body.detections,
      width: req.body.width,
      height: req.body.height,
      inferenceMs: req.body.inferenceMs,
      severity: req.body.severity ?? null,
      source: req.body.source === 'web' ? 'web' : 'phone',
      location: locationData(req.body.location),
      image: req.body.image ?? null,
      owner: req.user._id,
    });
    return res.status(201).json({ success: true, data: detectionData(detection, false) });
  } catch (error) {
    console.error('Scan save error:', error.message);
    return sendError(res, 500, 'Could not save the scan.');
  }
});

module.exports = router;
