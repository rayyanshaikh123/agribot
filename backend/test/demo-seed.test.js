const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { validateDatabase, parseArgs, prepareSeed, seed } = require('../src/tools/seed-demo-farm');

function fixture() {
  let state = { users: [{ _id: 'a', farm: 'old' }, { _id: 'b', farm: 'other' }], detections: [
    { id: 'legacy' }, { id: 'other', demoDatasetId: 'agribot-demo-v1:b' }, { id: 'old', demoDatasetId: 'agribot-demo-v1:a' },
  ], readings: [{ id: 'legacy' }, { id: 'other', demoDatasetId: 'agribot-demo-v1:b' }, { id: 'old', demoDatasetId: 'agribot-demo-v1:a' }] };
  let writes = 0, fail = false;
  const collections = {
    users: { updateOne: async (filter, update, { session }) => {
      writes++; const user = session.data.users.find((u) => u._id === filter._id);
      if (!user) return { matchedCount: 0 };
      user.farm = update.$set.farm; return { matchedCount: 1 };
    } },
  };
  for (const key of ['detections', 'readings']) collections[key] = {
    deleteMany: async (filter, { session }) => { writes++; session.data[key] = session.data[key].filter((x) => x.demoDatasetId !== filter.demoDatasetId); },
    insertMany: async (docs, { session }) => { writes++; if (fail) throw new Error('insert failed'); session.data[key].push(...structuredClone(docs)); },
  };
  return {
    collections, get state() { return state; }, get writes() { return writes; }, set fail(value) { fail = value; },
    startSession: async () => ({
      async withTransaction(fn) { this.data = structuredClone(state); await fn(); state = this.data; },
      async endSession() {},
    }),
  };
}
function prepared(user) {
  const demoDatasetId = `agribot-demo-v1:${user._id}`;
  return { demoDatasetId, farm: { name: 'demo' }, docs: [{ demoDatasetId, id: 'new' }], readings: [{ demoDatasetId, id: 'new' }] };
}
function args(f, extra = {}) { return { user: { _id: 'a' }, collections: f.collections, startSession: f.startSession, prepare: prepared, ...extra }; }

test('database guard requires explicit dedicated database', () => {
  assert.equal(validateDatabase('mongodb+srv://host/agribot_demo?retryWrites=true'), 'agribot_demo');
  assert.equal(validateDatabase('mongodb://a,b/custom', 'custom'), 'custom');
  for (const uri of ['', 'mongodb://host', 'mongodb://host/', 'mongodb://host/agribot', 'mongodb://host/agribot_demo_other']) {
    assert.throws(() => validateDatabase(uri));
  }
  assert.throws(() => validateDatabase('mongodb://host/admin', ''));
  assert.deepEqual(parseArgs(['--dry-run', 'DEMO@example.com']), { email: 'demo@example.com', dryRun: true });
  assert.throws(() => parseArgs(['--unknown']));
});

test('photo and model preparation errors occur before any write', async () => {
  const f = fixture();
  await assert.rejects(seed(args(f, { prepare: () => prepareSeed({ user: { _id: 'a' }, sharp: () => {}, photos: '/nonexistent-agribot-photos' }) })));
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'agribot-seed-test-'));
  try {
    fs.mkdirSync(path.join(dir, 'Late Blight'));
    fs.writeFileSync(path.join(dir, 'Late Blight', '1.jpg'), 'photo');
    const fakeSharp = () => ({ metadata: async () => ({ width: 400, height: 300 }), extract: () => ({ toBuffer: async () => Buffer.from('photo') }) });
    await assert.rejects(seed(args(f, { prepare: () => prepareSeed({ user: { _id: 'a' }, sharp: fakeSharp, photos: dir, runDetect: async () => { throw new Error('model inference failed'); } }) })), /model inference failed/);
    await assert.rejects(seed(args(f, { prepare: () => prepareSeed({ user: { _id: 'a' }, sharp: fakeSharp, photos: dir, runDetect: async () => ({ summary: { label: 'Late Blight' }, detections: [], width: 400, height: 300 }) }) })));
  } finally { fs.rmSync(dir, { recursive: true, force: true }); }
  assert.equal(f.writes, 0);
  assert.equal(f.state.users[0].farm, 'old');
});

test('dry run fully prepares but does not create session or write', async () => {
  const f = fixture(); let calls = 0;
  const output = await seed(args(f, { dryRun: true, prepare: (u) => { calls++; return prepared(u); }, startSession: () => { throw new Error('unexpected session'); } }));
  assert.equal(output.docs.length, 1); assert.equal(calls, 1); assert.equal(f.writes, 0);
});

test('repeated replacement preserves untagged and other account records', async () => {
  const f = fixture();
  await seed(args(f)); await seed(args(f));
  for (const key of ['detections', 'readings']) {
    assert.deepEqual(f.state[key].map((x) => x.id).sort(), ['legacy', 'new', 'other']);
  }
  assert.equal(f.state.users[0].farm.name, 'demo');
  assert.equal(f.state.users[1].farm, 'other');
});

test('transaction failure aborts farm and all replacement writes', async () => {
  const f = fixture(); const before = structuredClone(f.state); f.fail = true;
  await assert.rejects(seed(args(f)), /insert failed/);
  assert.deepEqual(f.state, before);
});

test('rejects wrong dataset identifier before opening transaction', async () => {
  const f = fixture();
  await assert.rejects(seed(args(f, { prepare: () => prepared({ _id: 'b' }) })), /Invalid prepared/);
  assert.equal(f.writes, 0);
});


test('prepared readings are explicitly labelled simulated', async () => {
  const demo = require('../src/data/demo-farm');
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'agribot-seed-status-'));
  try {
    for (const find of demo.finds) {
      fs.mkdirSync(path.join(dir, find.label), { recursive: true });
      fs.writeFileSync(path.join(dir, find.label, `${find.photo}.jpg`), find.label);
    }
    const fakeSharp = (buffer) => ({
      metadata: async () => ({ width: 400, height: 300 }),
      extract: () => ({ toBuffer: async () => buffer }),
      resize: () => ({ composite: () => ({ jpeg: () => ({ toBuffer: async () => Buffer.from('annotated') }) }) }),
    });
    const runDetect = async (buffer) => ({ summary: { label: buffer.toString(), status: 'healthy', confidence: 1 }, detections: [], width: 400, height: 300 });
    const result = await prepareSeed({ user: { _id: 'a' }, sharp: fakeSharp, runDetect, photos: dir, now: 1700000000000 });
    assert.ok(result.readings.length > 0);
    assert.ok(result.readings.every((item) => item.robot.status === 'demo: simulated seed readings'));
  } finally { fs.rmSync(dir, { recursive: true, force: true }); }
});
