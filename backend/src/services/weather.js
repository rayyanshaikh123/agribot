// Hourly weather forecast from Open-Meteo (free, no API key). Cached per location.
const FORECAST_URL = 'https://api.open-meteo.com/v1/forecast';
const CACHE_MS = 30 * 60 * 1000;
const cache = new Map();

// Today's date at the field, from the forecast's UTC offset.
const fieldDate = (utcOffsetSeconds) => new Date(Date.now() + utcOffsetSeconds * 1000).toISOString().slice(0, 10);

async function getForecast(latitude, longitude) {
  // ~1 km grid: nearby requests share one cached forecast.
  const key = `${latitude.toFixed(2)},${longitude.toFixed(2)}`;
  const hit = cache.get(key);
  // A forecast cached before midnight at the field would still call yesterday "today".
  if (hit && Date.now() - hit.at < CACHE_MS && fieldDate(hit.data.utcOffsetSeconds) === hit.data.today) return hit.data;

  const params = new URLSearchParams({
    latitude: String(latitude),
    longitude: String(longitude),
    hourly: 'temperature_2m,relative_humidity_2m,precipitation',
    daily: 'weather_code,temperature_2m_max,temperature_2m_min,precipitation_sum,precipitation_probability_max',
    timezone: 'auto',
    past_days: '1', // yesterday is needed for the two-day Hutton Criteria
    forecast_days: '8', // Open-Meteo counts days in UTC, so ask for one extra to always cover a week at the field
  });
  const response = await fetch(`${FORECAST_URL}?${params}`, { signal: AbortSignal.timeout(10000) });
  if (!response.ok) throw new Error(`Weather service returned HTTP ${response.status}.`);
  const body = await response.json();
  if (!body.hourly?.time?.length) throw new Error('Weather service returned no forecast.');

  const data = {
    timezone: body.timezone,
    utcOffsetSeconds: body.utc_offset_seconds ?? 0,
    // From the field's clock, not the day list: east of UTC, just after midnight, Open-Meteo
    // still lays its days out from yesterday.
    today: fieldDate(body.utc_offset_seconds ?? 0),
    hourly: body.hourly,
    daily: body.daily.time.map((date, i) => ({
      date,
      weatherCode: body.daily.weather_code[i],
      rainChance: body.daily.precipitation_probability_max?.[i] ?? null,
    })),
  };
  cache.set(key, { at: Date.now(), data });
  return data;
}

module.exports = { getForecast };
