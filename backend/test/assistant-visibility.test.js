const assert = require('node:assert/strict');
const test = require('node:test');

const Detection = require('../src/models/Detection');
const { createToolbox } = require('../src/services/assistant');

test('assistant scan history includes shared robot scans and only the requesting farmer phone scans', async (t) => {
  const filters = [];
  const query = {
    sort() { return this; },
    limit() { return this; },
    select() { return this; },
    async lean() { return []; },
  };
  t.mock.method(Detection, 'find', (filter) => {
    filters.push(filter);
    return query;
  });

  await createToolbox({ _id: 'farmer-a' }).get_recent_scans({ limit: 5 });
  await createToolbox({ _id: 'farmer-b' }).get_recent_scans({ limit: 5 });

  assert.deepEqual(filters, [
    { $or: [{ owner: null }, { owner: 'farmer-a' }] },
    { $or: [{ owner: null }, { owner: 'farmer-b' }] },
  ]);
});
