// Crop-disease scans shared by the robot routes and the phone scan routes.
const MAX_IMAGE_LENGTH = 1.5 * 1024 * 1024;

function isNumber(value) {
  return typeof value === 'number' && Number.isFinite(value);
}

// A clean { latitude, longitude, accuracy } or null when the input is not a valid position.
function locationData(location) {
  if (!isNumber(location?.latitude) || !isNumber(location?.longitude)) return null;
  if (Math.abs(location.latitude) > 90 || Math.abs(location.longitude) > 180) return null;
  const accuracy = location.accuracy ?? null;
  if (accuracy !== null && (!isNumber(accuracy) || accuracy < 0)) return null;
  return { latitude: location.latitude, longitude: location.longitude, accuracy };
}

function validateDetection(body) {
  const summary = body?.summary;
  if (!['healthy', 'disease', 'none'].includes(summary?.status)) return 'summary.status must be healthy, disease or none.';
  if (typeof summary?.label !== 'string') return 'summary.label is required.';
  if (!isNumber(summary?.confidence)) return 'summary.confidence must be a number.';
  if (!Array.isArray(body.detections)) return 'detections must be an array.';
  for (const item of body.detections) {
    if (typeof item?.label !== 'string' || !isNumber(item?.confidence)) return 'Each detection needs a label and confidence.';
    if (!Array.isArray(item.box) || item.box.length !== 4 || !item.box.every(isNumber)) return 'Each detection box must be [x1, y1, x2, y2].';
  }
  if (body.severity != null && (!isNumber(body.severity) || body.severity < 0 || body.severity > 100)) return 'severity must be a percentage.';
  if (body.location != null && !locationData(body.location)) return 'location needs a valid latitude and longitude, and accuracy in metres.';
  if (body.image != null) {
    if (typeof body.image !== 'string' || !body.image.startsWith('data:image/jpeg;base64,')) return 'image must be a JPEG data URI.';
    if (body.image.length > MAX_IMAGE_LENGTH) return 'image is too large.';
  }
  return null;
}

function detectionData(detection, includeImage = true) {
  return {
    id: detection._id.toString(),
    summary: detection.summary,
    detections: detection.detections,
    width: detection.width,
    height: detection.height,
    inferenceMs: detection.inferenceMs,
    severity: detection.severity ?? null,
    source: detection.source,
    location: locationData(detection.location),
    createdAt: detection.createdAt,
    ...(includeImage ? { image: detection.image } : {}),
  };
}

// Robot scans (no owner) are visible to every farmer; phone scans only to their owner.
function visibleTo(userId) {
  return { $or: [{ owner: null }, { owner: userId }] };
}

module.exports = { validateDetection, detectionData, locationData, visibleTo };
