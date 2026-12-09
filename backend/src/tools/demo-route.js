// The Pi's simulated route (pi/agribot/route.py) in JavaScript, so the demo seed can draw the
// route the robot drove before the Pi started. Keep the two in step.
const METRES_PER_DEGREE = 111320;

// [east, north] metres from the centre and heading in degrees at `now` seconds.
function routePoint(now, { rows = 6, rowLength = 48, rowGap = 7, speed = 0.8, bearing = 90 } = {}) {
  const legs = []; // [u0, v0, u1, v1]: u along the rows, v across them
  const u0 = -rowLength / 2;
  const v0 = (-(rows - 1) * rowGap) / 2;
  for (let row = 0; row < rows; row += 1) {
    const v = v0 + row * rowGap;
    const [start, end] = row % 2 === 0 ? [u0, -u0] : [-u0, u0];
    legs.push([start, v, end, v]);
    if (row < rows - 1) legs.push([end, v, end, v + rowGap]);
  }
  const total = legs.reduce((sum, [a, b, c, d]) => sum + Math.hypot(c - a, d - b), 0);

  // Out along the rows, then back the same way.
  let distance = (now * speed) % (2 * total);
  const backwards = distance > total;
  if (backwards) distance = 2 * total - distance;
  let [u, v, du, dv] = [legs[legs.length - 1][2], legs[legs.length - 1][3], 1, 0];
  for (const [au, av, bu, bv] of legs) {
    const length = Math.hypot(bu - au, bv - av);
    if (distance <= length) {
      const t = distance / length;
      [u, v] = [au + (bu - au) * t, av + (bv - av) * t];
      [du, dv] = backwards ? [au - bu, av - bv] : [bu - au, bv - av];
      break;
    }
    distance -= length;
  }

  // Turn the row frame to the map: u along the bearing, v 90 degrees anticlockwise of it.
  const b = (bearing * Math.PI) / 180;
  const along = [Math.sin(b), Math.cos(b)];
  const across = [-Math.cos(b), Math.sin(b)];
  const east = u * along[0] + v * across[0];
  const north = u * along[1] + v * across[1];
  const heading = (Math.atan2(du * along[0] + dv * across[0], du * along[1] + dv * across[1]) * 180) / Math.PI;
  return [east, north, (heading + 360) % 360];
}

// A point [east, north] metres from a centre, as { latitude, longitude }.
function offsetFrom({ latitude, longitude }, [east, north]) {
  return {
    latitude: latitude + north / METRES_PER_DEGREE,
    longitude: longitude + east / (METRES_PER_DEGREE * Math.cos((latitude * Math.PI) / 180)),
  };
}

module.exports = { routePoint, offsetFrom };
