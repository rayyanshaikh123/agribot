const assert = require('node:assert/strict');
const test = require('node:test');
const mongoose = require('mongoose');
const { seed, validateDatabase } = require('../src/tools/seed-demo-farm');

const uri = process.env.DEMO_TEST_MONGODB_URI;

test('replica-set demo seeding preserves unrelated data and rolls back partial writes', { skip: !uri }, async () => {
  validateDatabase(uri, 'agribot_demo_ci');
  const connection = await mongoose.createConnection(uri).asPromise();
  const collections = {
    users: connection.collection('users'), detections: connection.collection('detections'),
    readings: connection.collection('robotdatas'),
  };
  const user = { _id: new mongoose.Types.ObjectId() };
  const other = new mongoose.Types.ObjectId();
  const untaggedScan = new mongoose.Types.ObjectId();
  const untaggedReading = new mongoose.Types.ObjectId();
  const tag = `agribot-demo-v1:${user._id}`;
  const otherTag = `agribot-demo-v1:${other}`;
  const filter = { $or: [{ demoDatasetId: { $in: [tag, otherTag] } }, { _id: { $in: [untaggedScan, untaggedReading] } }] };
  const prepare = async () => ({
    farm: { name: 'Dedicated CI field', latitude: 20, longitude: 73 }, demoDatasetId: tag,
    docs: [{ _id: new mongoose.Types.ObjectId(), demoDatasetId: tag, summary: { status: 'disease', label: 'Early Blight', confidence: 0.94 } }],
    readings: [{ _id: new mongoose.Types.ObjectId(), demoDatasetId: tag, robot: { status: 'demo: simulated seed readings' } }],
  });
  const snapshot = async () => JSON.stringify({
    user: await collections.users.findOne({ _id: user._id }),
    scans: await collections.detections.find(filter).sort({ _id: 1 }).toArray(),
    readings: await collections.readings.find(filter).sort({ _id: 1 }).toArray(),
  });
  try {
    await collections.users.insertOne({ ...user, farm: { name: 'Before seed' } });
    await collections.detections.insertMany([{ _id: untaggedScan, owner: null }, { demoDatasetId: otherTag }]);
    await collections.readings.insertOne({ _id: untaggedReading, robot: { status: 'online' } });
    const options = { user, prepare, startSession: () => connection.startSession(), collections };

    await seed(options);
    await seed(options);
    assert.equal(await collections.detections.countDocuments({ demoDatasetId: tag }), 1);
    assert.equal(await collections.readings.countDocuments({ demoDatasetId: tag }), 1);
    assert.ok(await collections.detections.findOne({ _id: untaggedScan }));
    assert.ok(await collections.readings.findOne({ _id: untaggedReading }));
    assert.equal(await collections.detections.countDocuments({ demoDatasetId: otherTag }), 1);

    const before = await snapshot();
    await assert.rejects(seed({ ...options,
      prepare: async () => ({ ...await prepare(), farm: { name: 'Must roll back' } }),
      collections: { ...collections, readings: {
        deleteMany: (...args) => collections.readings.deleteMany(...args),
        insertMany: async () => { throw new Error('Injected final-write failure'); },
      } },
    }), /Injected final-write failure/);
    assert.equal(await snapshot(), before);
  } finally {
    await collections.users.deleteMany({ _id: user._id });
    await collections.detections.deleteMany(filter);
    await collections.readings.deleteMany(filter);
    await connection.close();
  }
});
