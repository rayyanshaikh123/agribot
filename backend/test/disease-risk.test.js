const assert = require('node:assert/strict');
const test = require('node:test');

const { assessForecast, summarizeDays, tomcastDsv } = require('../src/services/disease-risk');

// Builds Open-Meteo-style hourly arrays: one entry per day with a constant temperature,
// `humidHours` hours at 95 % RH (the rest at 60 %), and rain spread over the first hours.
function hourly(days) {
  const out = { time: [], temperature_2m: [], relative_humidity_2m: [], precipitation: [] };
  days.forEach(({ date, temp, minTemp = temp, humidHours = 0, rainMm = 0, rainHours = 0 }) => {
    for (let h = 0; h < 24; h += 1) {
      out.time.push(`${date}T${String(h).padStart(2, '0')}:00`);
      out.temperature_2m.push(h === 4 ? minTemp : temp);
      out.relative_humidity_2m.push(h < humidHours ? 95 : 60);
      out.precipitation.push(h < rainHours ? rainMm / rainHours : 0);
    }
  });
  return out;
}

test('summarizes hours into days', () => {
  const [day] = summarizeDays(hourly([{ date: '2026-10-20', temp: 22, minTemp: 15, humidHours: 7, rainMm: 3, rainHours: 2 }]));
  assert.equal(day.hours, 24);
  assert.equal(day.minTemp, 15);
  assert.equal(day.humidHours, 7);
  assert.equal(day.rainMm, 3);
  assert.equal(day.wetHours, 7);
});

test('TOMCAST severity values follow the published table', () => {
  assert.equal(tomcastDsv(6, 15), 0);
  assert.equal(tomcastDsv(7, 15), 1);
  assert.equal(tomcastDsv(21, 15), 3);
  assert.equal(tomcastDsv(3, 22), 1);
  assert.equal(tomcastDsv(13, 22), 3);
  assert.equal(tomcastDsv(21, 22), 4);
  assert.equal(tomcastDsv(23, 19), 4);
  assert.equal(tomcastDsv(24, 10), 0, 'too cold');
  assert.equal(tomcastDsv(24, 32), 0, 'too hot');
  assert.equal(tomcastDsv(0, null), 0, 'never wet');
});

test('late blight: one Hutton day is medium, two in a row is a Hutton Period (high)', () => {
  const { days } = assessForecast(hourly([
    { date: '2026-10-19', temp: 18, minTemp: 12, humidHours: 8 },
    { date: '2026-10-20', temp: 18, minTemp: 12, humidHours: 8 },
    { date: '2026-10-21', temp: 18, minTemp: 12, humidHours: 2 },
  ]));
  assert.deepEqual(days.map((d) => d.risks.lateBlight.level), ['medium', 'high', 'low']);
});

test('late blight needs a minimum of 10 C', () => {
  const { days } = assessForecast(hourly([
    { date: '2026-10-19', temp: 12, minTemp: 8, humidHours: 12 },
    { date: '2026-10-20', temp: 12, minTemp: 8, humidHours: 12 },
  ]));
  assert.ok(days.every((d) => d.risks.lateBlight.level === 'low'));
});

test('fromDate drops the context day but keeps it for the Hutton check', () => {
  const { days, headline } = assessForecast(hourly([
    { date: '2026-10-19', temp: 18, minTemp: 12, humidHours: 8 },
    { date: '2026-10-20', temp: 18, minTemp: 12, humidHours: 8 },
  ]), { fromDate: '2026-10-20' });
  assert.deepEqual(days.map((d) => d.date), ['2026-10-20']);
  assert.equal(days[0].risks.lateBlight.level, 'high');
  assert.deepEqual(headline, { level: 'high', date: '2026-10-20', disease: days[0].topDisease });
});

test('bacterial spot rises with warm rain, leaf curl with hot dry weather', () => {
  const { days } = assessForecast(hourly([
    { date: '2026-10-20', temp: 27, rainMm: 8, rainHours: 4 },
    { date: '2026-10-21', temp: 33 },
  ]));
  assert.equal(days[0].risks.bacterialSpot.level, 'high');
  assert.equal(days[0].risks.leafCurl.level, 'low');
  assert.equal(days[1].risks.leafCurl.level, 'high');
  assert.equal(days[1].risks.bacterialSpot.level, 'low');
});

test('every risk explains itself and names its basis', () => {
  const { days } = assessForecast(hourly([{ date: '2026-10-20', temp: 22, humidHours: 14 }]));
  for (const r of Object.values(days[0].risks)) {
    assert.ok(['low', 'medium', 'high'].includes(r.level));
    assert.ok(r.reason.length > 0 && r.basis.length > 0);
  }
});

test('partial days at the forecast edge are skipped', () => {
  const data = hourly([{ date: '2026-10-20', temp: 22 }]);
  for (const key of Object.keys(data)) data[key] = data[key].slice(0, 10);
  assert.equal(assessForecast(data).days.length, 0);
});
