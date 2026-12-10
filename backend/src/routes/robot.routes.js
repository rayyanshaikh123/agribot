const express = require('express');

const authenticateToken = require('../middleware/auth.middleware');
const authenticateRobot = require('../middleware/robot-auth.middleware');
const Detection = require('../models/Detection');
const RobotData = require('../models/RobotData');
const { detectionData, locationData, validateDetection, visibleTo } = require('../services/detections');
const presence = require('../services/robot-presence');
const { metresBetween, simplifyTrack } = require('../services/track');

const HISTORY_RANGES = { hour: 3600e3, day: 86400e3, week: 7 * 86400e3 };
const ROBOT_FIX_MAX_AGE_MS = 10 * 60e3;

// Where the robot is now: its heartbeat position, else its latest reading if recent.
async function robotLocation() {
  const live = presence.location();
  if (live) return live;
  const latest = await RobotData.findOne({ createdAt: { $gte: new Date(Date.now() - ROBOT_FIX_MAX_AGE_MS) } })
    .sort({ createdAt: -1 })
    .select('location')
    .lean();
  return latest ? locationData(latest.location) : null;
}

function isNumber(value) {
  return typeof value === 'number' && Number.isFinite(value);
}

function validateRobotData(body) {
  const sensors = body?.sensors;
  const robot = body?.robot;
  const location = body?.location;

  if (sensors?.soilMoisture != null && !isNumber(sensors.soilMoisture)) return 'sensors.soilMoisture must be a number or null.';
  if (!isNumber(sensors?.temperature)) return 'sensors.temperature must be a number.';
  if (!isNumber(sensors?.humidity)) return 'sensors.humidity must be a number.';
  if (!isNumber(sensors?.rainfall)) return 'sensors.rainfall must be a number.';
  if (sensors?.ph !== null && sensors?.ph !== undefined && !isNumber(sensors.ph)) return 'sensors.ph must be a number or null.';
  if (typeof robot?.status !== 'string' || !robot.status.trim()) return 'robot.status is required.';
  if (!isNumber(location?.latitude)) return 'location.latitude must be a number.';
  if (!isNumber(location?.longitude)) return 'location.longitude must be a number.';

  return null;
}

const HISTORY_BUCKETS = 48;
const HISTORY_FIELDS = ['soilMoisture', 'temperature', 'humidity', 'rainfall', 'ph'];

// Averages readings into fixed time buckets so charts stay light for any range.
function bucketReadings(readings, since, spanMs) {
  const size = spanMs / HISTORY_BUCKETS;
  const buckets = new Map();
  for (const reading of readings) {
    const index = Math.min(HISTORY_BUCKETS - 1, Math.floor((reading.createdAt - since) / size));
    const bucket = buckets.get(index) ?? { count: 0, sums: {}, counts: {} };
    bucket.count += 1;
    for (const field of HISTORY_FIELDS) {
      const value = reading.sensors[field];
      if (isNumber(value)) {
        bucket.sums[field] = (bucket.sums[field] ?? 0) + value;
        bucket.counts[field] = (bucket.counts[field] ?? 0) + 1;
      }
    }
    buckets.set(index, bucket);
  }
  return [...buckets.entries()]
    .sort(([a], [b]) => a - b)
    .map(([index, bucket]) => {
      const point = { at: new Date(since.getTime() + (index + 0.5) * size).toISOString(), samples: bucket.count };
      for (const field of HISTORY_FIELDS) {
        point[field] = bucket.counts[field] ? Math.round((bucket.sums[field] / bucket.counts[field]) * 10) / 10 : null;
      }
      return point;
    });
}

function dashboardData(robotData) {
  return {
    sensors: {
      soilMoisture: robotData.sensors.soilMoisture ?? null,
      temperature: robotData.sensors.temperature,
      humidity: robotData.sensors.humidity,
      rainfall: robotData.sensors.rainfall,
      ph: robotData.sensors.ph,
    },
    robot: {
      status: robotData.robot.status,
      lastUpdated: robotData.robot.lastUpdated,
    },
    location: {
      latitude: robotData.location.latitude,
      longitude: robotData.location.longitude,
    },
  };
}

function sendError(res, status, message) {
  return res.status(status).json({ success: false, message });
}

module.exports = function createRobotRoutes(io) {
  const router = express.Router();

  // ---------------------------------------------------------------- robot ->
  router.post('/data', authenticateRobot, async (req, res) => {
    const validationError = validateRobotData(req.body);
    if (validationError) return sendError(res, 400, validationError);

    try {
      const robotData = await RobotData.create({
        sensors: req.body.sensors,
        robot: {
          status: req.body.robot.status.trim(),
          lastUpdated: new Date(),
        },
        location: req.body.location,
      });
      const data = dashboardData(robotData);

      io.emit('robot:data', data);

      return res.status(201).json({
        success: true,
        message: 'Robot data stored successfully.',
        data,
      });
    } catch (error) {
      console.error('Robot data storage error:', error.message);
      return sendError(res, 500, 'Could not store robot data.');
    }
  });

  // The Pi calls this every few seconds; the response carries queued app commands.
  router.post('/heartbeat', authenticateRobot, (req, res) => {
    const commands = presence.recordHeartbeat(io, req.body);
    return res.json({ success: true, commands });
  });

  router.post('/detections', authenticateRobot, async (req, res) => {
    const validationError = validateDetection(req.body);
    if (validationError) return sendError(res, 400, validationError);

    try {
      const detection = await Detection.create({
        summary: req.body.summary,
        detections: req.body.detections,
        width: req.body.width,
        height: req.body.height,
        inferenceMs: req.body.inferenceMs,
        source: req.body.source,
        // The robot pins its finds where it stands when it does not send a position itself.
        location: locationData(req.body.location) ?? (await robotLocation()),
        image: req.body.image ?? null,
      });
      const data = detectionData(detection);
      io.emit('robot:detection', data);
      return res.status(201).json({ success: true, data: { id: data.id } });
    } catch (error) {
      console.error('Detection storage error:', error.message);
      return sendError(res, 500, 'Could not store detection.');
    }
  });

  router.post('/commands/:id/result', authenticateRobot, (req, res) => {
    io.emit('robot:command', {
      id: req.params.id,
      ok: req.body?.ok === true,
      message: typeof req.body?.message === 'string' ? req.body.message : null,
    });
    return res.json({ success: true });
  });

  // ---------------------------------------------------------------- farmer ->
  router.get('/dashboard', authenticateToken, async (req, res) => {
    try {
      const latestRobotData = await RobotData.findOne().sort({ createdAt: -1 });
      if (!latestRobotData) return sendError(res, 404, 'No robot data available');
      return res.json({ success: true, data: dashboardData(latestRobotData) });
    } catch (error) {
      console.error('Robot dashboard query error:', error.message);
      return sendError(res, 500, 'Could not retrieve robot dashboard data.');
    }
  });

  router.get('/history', authenticateToken, async (req, res) => {
    const range = HISTORY_RANGES[req.query.range] ? req.query.range : 'day';
    try {
      const since = new Date(Date.now() - HISTORY_RANGES[range]);
      const readings = await RobotData.find({ createdAt: { $gte: since } })
        .sort({ createdAt: 1 })
        .select('sensors createdAt')
        .lean();
      return res.json({ success: true, data: { range, readings: bucketReadings(readings, since, HISTORY_RANGES[range]) } });
    } catch (error) {
      console.error('Robot history query error:', error.message);
      return sendError(res, 500, 'Could not retrieve reading history.');
    }
  });

  router.get('/status', authenticateToken, (req, res) => res.json({ success: true, data: presence.status() }));

  // The robot's route over the last `hours` (default 6, at most 48), oldest first.
  // `near=lat,lon` keeps only positions within 1.5 km of the farm.
  router.get('/track', authenticateToken, async (req, res) => {
    const hours = Math.min(Math.max(Number.parseFloat(req.query.hours) || 6, 0.1), 48);
    const [nearLat, nearLon] = String(req.query.near ?? '').split(',').map(Number.parseFloat);
    const near = Number.isFinite(nearLat) && Number.isFinite(nearLon) ? { latitude: nearLat, longitude: nearLon } : null;
    try {
      const readings = await RobotData.find({ createdAt: { $gte: new Date(Date.now() - hours * 3600e3) } })
        .sort({ createdAt: 1 })
        .select('location createdAt')
        .lean();
      const points = readings
        .map((r) => ({ latitude: r.location.latitude, longitude: r.location.longitude, at: r.createdAt }))
        .filter((p) => !near || metresBetween(near, p) <= 1500);
      return res.json({ success: true, data: simplifyTrack(points) });
    } catch (error) {
      console.error('Robot track query error:', error.message);
      return sendError(res, 500, 'Could not retrieve the robot route.');
    }
  });

  router.post('/commands', authenticateToken, (req, res) => {
    try {
      const command = presence.enqueueCommand(io, req.body?.type);
      return res.status(202).json({ success: true, data: command });
    } catch (error) {
      return sendError(res, error.status || 500, error.message);
    }
  });

  // `located=1` keeps only scans with a position (for the field map), `days` limits how far back.
  router.get('/detections', authenticateToken, async (req, res) => {
    const located = req.query.located === '1' || req.query.located === 'true';
    const limit = Math.min(Math.max(Number.parseInt(req.query.limit, 10) || 12, 1), located ? 300 : 50);
    const days = Number.parseInt(req.query.days, 10);
    const filter = {
      ...visibleTo(req.user._id),
      ...(located ? { 'location.latitude': { $type: 'number' } } : {}),
      ...(days > 0 ? { createdAt: { $gte: new Date(Date.now() - days * 86400e3) } } : {}),
    };
    try {
      const detections = await Detection.find(filter).sort({ createdAt: -1 }).limit(limit).select('-image');
      return res.json({ success: true, data: detections.map((item) => detectionData(item, false)) });
    } catch (error) {
      console.error('Detection list error:', error.message);
      return sendError(res, 500, 'Could not retrieve scans.');
    }
  });

  router.get('/detections/latest', authenticateToken, async (req, res) => {
    try {
      const detection = await Detection.findOne(visibleTo(req.user._id)).sort({ createdAt: -1 });
      return res.json({ success: true, data: detection ? detectionData(detection) : null });
    } catch (error) {
      console.error('Latest detection error:', error.message);
      return sendError(res, 500, 'Could not retrieve the latest scan.');
    }
  });

  router.get('/detections/:id', authenticateToken, async (req, res) => {
    try {
      const detection = await Detection.findOne({ _id: req.params.id, ...visibleTo(req.user._id) });
      if (!detection) return sendError(res, 404, 'Scan not found.');
      return res.json({ success: true, data: detectionData(detection) });
    } catch (error) {
      if (error.name === 'CastError') return sendError(res, 404, 'Scan not found.');
      console.error('Detection lookup error:', error.message);
      return sendError(res, 500, 'Could not retrieve the scan.');
    }
  });

  return router;
};
