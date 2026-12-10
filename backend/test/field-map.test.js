const assert = require('node:assert/strict');
const test = require('node:test');

const { locationData, validateDetection } = require('../src/services/detections');
const { farmData, validBoundary } = require('../src/services/farm');
const { metresBetween, simplifyTrack } = require('../src/services/track');
const { routePoint } = require('../src/tools/demo-route');

const scan = { summary: { status: 'disease', label: 'Early Blight', confidence: 0.9 }, detections: [] };

test('a scan may carry a position, which must be valid', () => {
  assert.equal(validateDetection({ ...scan, location: { latitude: 20.01, longitude: 73.79, accuracy: 6 } }), null);
  assert.equal(validateDetection(scan), null, 'the position is optional');
  assert.match(validateDetection({ ...scan, location: { latitude: 95, longitude: 73 } }), /location/);
  assert.match(validateDetection({ ...scan, location: { latitude: 20, longitude: 73, accuracy: -1 } }), /location/);
  assert.deepEqual(locationData({ latitude: 20, longitude: 73 }), { latitude: 20, longitude: 73, accuracy: null });
  assert.equal(locationData({ latitude: null, longitude: null }), null);
});

test('a field boundary needs at least three valid corners', () => {
  const square = [[20, 73.79], [20, 73.7905], [20.0005, 73.7905], [20.0005, 73.79]];
  assert.equal(validBoundary(square), true);
  assert.equal(validBoundary(square.slice(0, 2)), false);
  assert.equal(validBoundary([[20, 73], [20, 200], [21, 73]]), false);
  assert.equal(validBoundary([[20, 73], [20, 74], 'x']), false);
  assert.deepEqual(farmData({ latitude: 20, longitude: 73.79, boundary: square }).boundary, square);
  assert.equal(farmData({ latitude: 20, longitude: 73.79 }).boundary, null);
});

test('the robot route skips a parked robot and stays within the point budget', () => {
  const at = (i, metresNorth) => ({ latitude: 20 + metresNorth / 111195, longitude: 73.79, at: new Date(i * 1000) });
  assert.ok(Math.abs(metresBetween(at(0, 0), at(1, 10)) - 10) < 0.05);

  const parked = [at(0, 0), at(1, 0.1), at(2, 0.2), at(3, 5)];
  assert.deepEqual(simplifyTrack(parked).map((p) => p.at.getTime()), [0, 3000]);

  const moved = [at(0, 0), at(1, 5), at(2, 5000), at(3, 5004)];
  assert.deepEqual(simplifyTrack(moved).map((p) => p.at.getTime()), [2000, 3000], 'the route restarts after a jump');

  const drive = Array.from({ length: 3000 }, (_, i) => at(i, i));
  const thinned = simplifyTrack(drive, { maxPoints: 100 });
  assert.equal(thinned.length, 100);
  assert.equal(thinned[0], drive[0]);
  assert.equal(thinned[99], drive[2999], 'the latest position is kept');
});

test('the demo route matches the Pi route (pi/agribot/route.py)', () => {
  const round = (values) => values.map((v) => Math.round(v * 10) / 10);
  // Values printed by the Python version for the same inputs.
  assert.deepEqual(round(routePoint(0, { rows: 6, rowLength: 48, rowGap: 7, bearing: 90 })), [-24, -17.5, 90]);
  assert.deepEqual(round(routePoint(30, { rows: 6, rowLength: 48, rowGap: 7, bearing: 90 })), [0, -17.5, 90]);
  assert.deepEqual(round(routePoint(0, { rows: 13, rowLength: 50, rowGap: 12, bearing: 0 })), [72, -25, 0]);
  assert.deepEqual(round(routePoint(70, { rows: 13, rowLength: 50, rowGap: 12, bearing: 0, speed: 1 })), [60, 17, 180]);
});
