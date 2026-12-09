// The robot's route for the field map, built from the positions in its readings.
const EARTH_RADIUS_M = 6371000;

function metresBetween(a, b) {
  const toRad = Math.PI / 180;
  const dLat = (b.latitude - a.latitude) * toRad;
  const dLon = (b.longitude - a.longitude) * toRad * Math.cos(((a.latitude + b.latitude) / 2) * toRad);
  return Math.hypot(dLat, dLon) * EARTH_RADIUS_M;
}

// Keeps the route since the last jump of more than `maxJumpM` (the robot was moved or its
// configured spot changed; it cannot drive that far between readings), drops points less than
// `minStepM` from the last kept one (a parked robot reports the same spot over and over), then
// thins evenly to at most `maxPoints`, keeping the latest point.
function simplifyTrack(points, { minStepM = 0.5, maxJumpM = 150, maxPoints = 1000 } = {}) {
  let kept = [];
  for (const point of points) {
    const last = kept[kept.length - 1];
    if (last && metresBetween(last, point) > maxJumpM) kept = [];
    if (!kept.length || metresBetween(kept[kept.length - 1], point) >= minStepM) kept.push(point);
  }
  if (kept.length <= maxPoints) return kept;
  const step = (kept.length - 1) / (maxPoints - 1);
  return Array.from({ length: maxPoints }, (_, i) => kept[Math.round(i * step)]);
}

module.exports = { metresBetween, simplifyTrack };
