const assert = require('node:assert/strict');
const test = require('node:test');
const mongoose = require('mongoose');
const connectDatabase = require('../src/config/db');

function environment(t, values) {
  const saved = {};
  for (const [key, value] of Object.entries(values)) { saved[key] = process.env[key]; process.env[key] = value; }
  t.after(() => { for (const [key, value] of Object.entries(saved)) {
    if (value === undefined) delete process.env[key]; else process.env[key] = value;
  } });
}

test('demo server refuses the production database before connecting', async (t) => {
  environment(t, { AGRIBOT_DEMO: 'true', DEMO_DATABASE_NAME: 'agribot_demo', MONGODB_URI: 'mongodb://127.0.0.1/agribot' });
  const connect = t.mock.method(mongoose, 'connect', async () => assert.fail('unsafe connection attempted'));
  await assert.rejects(connectDatabase(), /dedicated demo database/);
  assert.equal(connect.mock.callCount(), 0);
});

test('demo server verifies the connected database too', async (t) => {
  environment(t, { AGRIBOT_DEMO: 'true', DEMO_DATABASE_NAME: 'agribot_demo', MONGODB_URI: 'mongodb://127.0.0.1/agribot_demo' });
  t.mock.method(mongoose, 'connect', async () => {});
  const disconnect = t.mock.method(mongoose, 'disconnect', async () => {});
  const descriptor = Object.getOwnPropertyDescriptor(mongoose.connection, 'name');
  Object.defineProperty(mongoose.connection, 'name', { value: 'wrong_database', configurable: true });
  t.after(() => {
    if (descriptor) Object.defineProperty(mongoose.connection, 'name', descriptor);
    else delete mongoose.connection.name;
  });
  await assert.rejects(connectDatabase(), /Connected database/);
  assert.equal(disconnect.mock.callCount(), 1);
});

test('demo server accepts its explicitly configured dedicated database', async (t) => {
  environment(t, { AGRIBOT_DEMO: 'true', DEMO_DATABASE_NAME: 'agribot_demo', MONGODB_URI: 'mongodb://127.0.0.1/agribot_demo' });
  t.mock.method(mongoose, 'connect', async () => {});
  const descriptor = Object.getOwnPropertyDescriptor(mongoose.connection, 'name');
  Object.defineProperty(mongoose.connection, 'name', { value: 'agribot_demo', configurable: true });
  t.after(() => {
    if (descriptor) Object.defineProperty(mongoose.connection, 'name', descriptor);
    else delete mongoose.connection.name;
  });
  await connectDatabase();
});

test('ordinary backend can still connect to its existing database', async (t) => {
  environment(t, { AGRIBOT_DEMO: '', MONGODB_URI: 'mongodb://127.0.0.1/agribot' });
  const connect = t.mock.method(mongoose, 'connect', async () => {});
  await connectDatabase();
  assert.equal(connect.mock.callCount(), 1);
});
