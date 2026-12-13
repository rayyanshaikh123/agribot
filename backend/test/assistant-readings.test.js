const assert = require('node:assert/strict');
const test = require('node:test');
const RobotData = require('../src/models/RobotData');
const { createToolbox } = require('../src/services/assistant');

for (const status of ['demo: simulated seed readings', 'online (demo: simulated temperature/humidity)']) {
  test(`assistant labels ${status} as sample data`, async (t) => {
    t.mock.method(RobotData, 'findOne', () => ({ sort: () => ({ lean: async () => ({
      sensors: { temperature: 27, humidity: 65, ph: null },
      robot: { status }, createdAt: new Date(Date.now() - 7 * 3600e3),
    }) }) }));
    const result = await createToolbox({ _id: 'demo' }).get_field_readings();
    assert.equal(result.source, 'simulated');
    assert.match(result.note, /not physical measurements/);
    assert.match(result.note, /7 hours old/);
    assert.equal(result.ph, null);
  });
}

test('assistant distinguishes a recent physical reading from demo data', async (t) => {
  t.mock.method(RobotData, 'findOne', () => ({ sort: () => ({ lean: async () => ({
    sensors: { temperature: 27 }, robot: { status: 'online' }, createdAt: new Date(),
  }) }) }));
  const result = await createToolbox({ _id: 'farmer' }).get_field_readings();
  assert.equal(result.source, 'robot');
  assert.equal(result.note, undefined);
});
