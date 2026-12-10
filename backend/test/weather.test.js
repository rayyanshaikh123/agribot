const assert = require('node:assert/strict');
const test = require('node:test');

const { getForecast } = require('../src/services/weather');

const IST = 5.5 * 3600;

// Stubs fetch with a minimal Open-Meteo answer for a field in India, and counts the calls.
function stubOpenMeteo(t) {
  const calls = { count: 0 };
  t.mock.method(global, 'fetch', async () => {
    calls.count += 1;
    return {
      ok: true,
      json: async () => ({
        timezone: 'Asia/Kolkata',
        utc_offset_seconds: IST,
        hourly: { time: ['2026-10-20T00:00'], temperature_2m: [25], relative_humidity_2m: [70], precipitation: [0] },
        daily: { time: ['2026-10-19', '2026-10-20'], weather_code: [0, 1], precipitation_probability_max: [0, 10] },
      }),
    };
  });
  return calls;
}

test('a cached forecast is reused within the same day at the field', async (t) => {
  const calls = stubOpenMeteo(t);
  t.mock.timers.enable({ apis: ['Date'], now: Date.parse('2026-10-20T08:00:00Z') }); // 13:30 in India
  await getForecast(10.01, 70.01);
  t.mock.timers.tick(10 * 60 * 1000);
  const data = await getForecast(10.01, 70.01);
  assert.equal(calls.count, 1);
  assert.equal(data.today, '2026-10-20');
});

test('just after midnight at the field, today is the new day and the forecast is fetched again', async (t) => {
  const calls = stubOpenMeteo(t);
  t.mock.timers.enable({ apis: ['Date'], now: Date.parse('2026-10-20T18:20:00Z') }); // 23:50 in India
  assert.equal((await getForecast(11.01, 71.01)).today, '2026-10-20');
  t.mock.timers.tick(20 * 60 * 1000); // 00:10 in India, still 20 October in UTC
  const data = await getForecast(11.01, 71.01);
  assert.equal(calls.count, 2);
  assert.equal(data.today, '2026-10-21');
});
