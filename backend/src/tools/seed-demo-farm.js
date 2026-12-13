// Sets up the demo farm (src/data/demo-farm.js) for a farmer account: the field and its edge,
// a week of finds with real test photos and the model's real results, and a day of robot
// readings along its route. Run it again just before a demo so "3 h ago" stays true; it
// replaces its own data each time. Development and demo only.
//
//   npm run seed:demo                 (the demo@agribot.app account)
//   npm run seed:demo -- me@farm.com  (another account)

const fs = require('fs');
const path = require('path');
const mongoose = require('mongoose');

const connectDatabase = require('../config/db');
const validateDatabase = require('../config/demo-database');
const demo = require('../data/demo-farm');
const Detection = require('../models/Detection');
const RobotData = require('../models/RobotData');
const User = require('../models/User');
const { detect } = require('../services/leaf-detector');
const { offsetFrom, routePoint } = require('./demo-route');

const PHOTOS = path.resolve(__dirname, '../../../ai/test_images');
const COLOURS = { Healthy: '#22C55E', 'Bacterial Spot': '#F97316', 'Early Blight': '#EAB308', 'Late Blight': '#EF4444', 'Yellow Leaf Curl Virus': '#A855F7' };
const HOUR = 3600e3;
const SEEDED_ROBOT_STATUS = 'demo: simulated seed readings';

function areaAcres(points) {
  const lat0 = (points.reduce((s, p) => s + p[0], 0) / points.length) * (Math.PI / 180);
  const xy = points.map(([lat, lon]) => [lon * 111320 * Math.cos(lat0), lat * 111320]);
  let twice = 0;
  xy.forEach(([x1, y1], i) => {
    const [x2, y2] = xy[(i + 1) % xy.length];
    twice += x1 * y2 - x2 * y1;
  });
  return Math.abs(twice) / 2 / 4046.8564224;
}

// Robot finds sit on the rows it drives: snap across the rows to the nearest one.
function onRow([east, north], { rows, rowGap, rowLength, bearing }) {
  if (bearing % 180 !== 0) return [east, north]; // only north-south rows are snapped
  const half = ((rows - 1) * rowGap) / 2;
  const snapped = Math.max(-half, Math.min(half, Math.round((east + half) / rowGap) * rowGap - half));
  return [snapped, Math.max(-rowLength / 2, Math.min(rowLength / 2, north))];
}

// The middle of a photo at 4:3, the shape the app shows scan photos in.
async function crop43(sharp, buffer) {
  const { width, height } = await sharp(buffer).metadata();
  const h = Math.min(height, Math.round((width * 3) / 4));
  const w = Math.min(width, Math.round((h * 4) / 3));
  return sharp(buffer)
    .extract({ left: Math.round((width - w) / 2), top: Math.round((height - h) / 2), width: w, height: h })
    .toBuffer();
}

// The photo enlarged, with each leaf boxed and labelled like the Pi's annotations.
async function annotate(sharp, buffer, result) {
  const size = 560;
  const s = size / Math.max(result.width, result.height);
  const [w, h] = [Math.round(result.width * s), Math.round(result.height * s)];
  const marks = result.detections.map((d) => {
    const [x1, y1, x2, y2] = d.box.map((v) => Math.round(v * s));
    const colour = COLOURS[d.label] ?? '#FFFFFF';
    const text = `${d.label} ${Math.round(d.confidence * 100)}%`;
    const ty = y1 >= 30 ? y1 - 30 : y1;
    return `<rect x="${x1}" y="${y1}" width="${x2 - x1}" height="${y2 - y1}" fill="none" stroke="${colour}" stroke-width="5"/>
      <rect x="${x1}" y="${ty}" width="${text.length * 11 + 16}" height="30" fill="${colour}"/>
      <text x="${x1 + 8}" y="${ty + 21}" font-family="Arial, sans-serif" font-size="19" font-weight="bold" fill="#ffffff">${text}</text>`;
  });
  const svg = Buffer.from(`<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}">${marks.join('')}</svg>`);
  const jpeg = await sharp(buffer).resize(w, h).composite([{ input: svg }]).jpeg({ quality: 82 }).toBuffer();
  return { jpeg, scale: s, width: w, height: h };
}

// Readings that follow a day: warm afternoons, humid nights, soil watered at 6 am.
function reading(at) {
  const hour = new Date(at).getHours() + new Date(at).getMinutes() / 60;
  const wave = Math.cos((2 * Math.PI * (hour - 15)) / 24);
  const wobble = (k) => Math.sin(at / 7.3e5 + k) * 0.6 + Math.sin(at / 2.9e6 + k * 3) * 0.4;
  const sinceWatering = (hour - 6 + 24) % 24;
  return {
    soilMoisture: Math.round((58 - sinceWatering * 0.65 + wobble(1)) * 10) / 10,
    temperature: Math.round((27 + 6 * wave + wobble(2)) * 10) / 10,
    humidity: Math.round(62 - 18 * wave + wobble(3) * 2),
    rainfall: 0,
    ph: Math.round((6.6 + wobble(4) * 0.1) * 100) / 100,
  };
}

async function prepareSeed({ user, sharp, runDetect = detect, now = Date.now(), photos = PHOTOS }) {
  if (!user?._id) throw new Error('A demo account is required.');
  if (typeof sharp !== 'function' || typeof runDetect !== 'function') throw new Error('Image processing and inference are required.');
  const { route } = demo;
  const centre = { latitude: route.latitude, longitude: route.longitude };
  const centroid = demo.boundary.reduce((s, [lat, lon]) => [s[0] + lat / demo.boundary.length, s[1] + lon / demo.boundary.length], [0, 0]);
  const farm = {
    name: demo.name,
    latitude: Math.round(centroid[0] * 1e6) / 1e6,
    longitude: Math.round(centroid[1] * 1e6) / 1e6,
    areaAcres: Math.round(areaAcres(demo.boundary) * 100) / 100,
    crop: 'tomato',
    plantedAt: new Date(now - demo.cropAgeDays * 24 * HOUR),
    boundary: demo.boundary,
  };
  // Account-specific identity covers shared robot scans as well as owned phone scans.
  const demoDatasetId = `agribot-demo-v1:${user._id}`;
  const docs = [];
  for (const find of demo.finds) {
    const file = path.join(photos, find.label, `${find.photo}.jpg`);
    const buffer = await crop43(sharp, fs.readFileSync(file));
    const result = await runDetect(buffer);
    if (result.summary.label !== find.label) console.warn(`  ${find.label} ${find.photo}.jpg: the model says ${result.summary.label}`);
    const robot = find.by === 'robot';
    const at = new Date(now - find.hoursAgo * HOUR);
    const position = offsetFrom(centre, robot ? onRow(find.at, route) : find.at);
    const { jpeg, scale, width, height } = await annotate(sharp, buffer, result);
    docs.push({
      _id: new mongoose.Types.ObjectId(), demoDatasetId,
      summary: result.summary,
      detections: result.detections.map((d) => ({ classId: d.classId, label: d.label, confidence: d.confidence, box: d.box.map((v) => Math.round(v * scale)) })),
      width, height, inferenceMs: result.inferenceMs, severity: find.severity ?? null,
      source: robot ? 'camera' : 'phone', owner: robot ? null : user._id,
      location: { latitude: position.latitude, longitude: position.longitude, accuracy: robot ? null : 4 },
      image: `data:image/jpeg;base64,${jpeg.toString('base64')}`, createdAt: at, updatedAt: at,
    });
  }
  const readings = [];
  for (let at = now - 24 * HOUR; at <= now; at += at < now - 2 * HOUR ? 60e3 : 10e3) {
    const [east, north] = routePoint(at / 1000, route);
    const date = new Date(at);
    readings.push({ demoDatasetId, sensors: reading(at), robot: { status: SEEDED_ROBOT_STATUS, lastUpdated: date },
      location: offsetFrom(centre, [east, north]), createdAt: date, updatedAt: date });
  }
  return { farm, docs, readings, demoDatasetId };
}

// Preparation always completes before the first write, including on dry runs.
async function seed({ user, prepare, startSession, dryRun = false, collections }) {
  if (!user?._id || typeof prepare !== 'function' || !collections) throw new Error('Missing seed inputs.');
  const prepared = await prepare(user);
  const { farm, docs, readings, demoDatasetId } = prepared;
  if (!farm || !Array.isArray(docs) || !docs.length || !Array.isArray(readings) || !readings.length || demoDatasetId !== `agribot-demo-v1:${user._id}` ||
      [...docs, ...readings].some((doc) => doc.demoDatasetId !== demoDatasetId)) throw new Error('Invalid prepared demo dataset.');
  if (dryRun) return prepared;
  if (typeof startSession !== 'function') throw new Error('MongoDB transaction support is required.');
  const session = await startSession();
  try {
    await session.withTransaction(async () => {
      const result = await collections.users.updateOne({ _id: user._id }, { $set: { farm } }, { session });
      if (result.matchedCount !== 1) throw new Error('Demo account no longer exists.');
      await collections.detections.deleteMany({ demoDatasetId }, { session });
      await collections.readings.deleteMany({ demoDatasetId }, { session });
      await collections.detections.insertMany(docs, { session });
      await collections.readings.insertMany(readings, { session });
    });
  } finally {
    await session.endSession();
  }
  return prepared;
}

function parseArgs(args) {
  let email = null, dryRun = false;
  for (const arg of args) {
    if (arg === '--dry-run') dryRun = true;
    else if (arg.startsWith('-') || email) throw new Error('Usage: npm run seed:demo -- [email] [--dry-run]');
    else email = arg.trim().toLowerCase();
  }
  email ||= 'demo@agribot.app';
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) throw new Error('A valid account email is required.');
  return { email, dryRun };
}

async function main() {
  require('dotenv').config();
  const { email, dryRun } = parseArgs(process.argv.slice(2));
  const expected = validateDatabase(process.env.MONGODB_URI, process.env.DEMO_DATABASE_NAME || 'agribot_demo');
  let sharp;
  try { sharp = require('sharp'); } catch { throw new Error('sharp is not installed. Run "npm install" in backend.'); }
  await connectDatabase();
  if (mongoose.connection.name !== expected) throw new Error('Connected database does not match the dedicated demo database.');
  const user = await User.findOne({ email });
  if (!user) throw new Error(`No account for ${email}. Sign up in the app first.`);
  const prepared = await seed({ user, dryRun, prepare: (account) => prepareSeed({ user: account, sharp }),
    startSession: () => mongoose.startSession(),
    collections: { users: User.collection, detections: Detection.collection, readings: RobotData.collection } });
  console.log(`${dryRun ? 'Dry run: prepared' : 'Committed'} ${prepared.docs.length} finds and ${prepared.readings.length} readings for ${email}.`);
  const r = demo.route;
  console.log(`Pi demo settings: SIMULATE_ROUTE=true ROBOT_LATITUDE=${r.latitude} ROBOT_LONGITUDE=${r.longitude} ROUTE_ROWS=${r.rows} ROUTE_ROW_LENGTH=${r.rowLength} ROUTE_ROW_GAP=${r.rowGap} ROUTE_SPEED=${r.speed} ROUTE_BEARING=${r.bearing} AUTO_SCAN_INTERVAL_SECONDS=0`);
}

if (require.main === module) {
  main().catch((error) => { console.error(`Demo seed failed: ${error.message}`); process.exitCode = 1; })
    .finally(() => mongoose.disconnect());
}

module.exports = { validateDatabase, parseArgs, prepareSeed, seed };
