// Farm profile helpers and the field forecast, shared by the farm routes and the assistant.
const RobotData = require('../models/RobotData');
const User = require('../models/User');
const { assessForecast } = require('./disease-risk');
const { getForecast } = require('./weather');

// Used when the farmer has not set a field location and no robot has reported one.
const DEFAULT_LOCATION = { latitude: 19.047838, longitude: 72.872712 };

function isNumber(value) {
  return typeof value === 'number' && Number.isFinite(value);
}

function farmData(farm) {
  if (!farm || !isNumber(farm.latitude) || !isNumber(farm.longitude)) return null;
  return {
    name: farm.name || null,
    latitude: farm.latitude,
    longitude: farm.longitude,
    areaAcres: isNumber(farm.areaAcres) ? farm.areaAcres : null,
    crop: farm.crop || 'tomato',
    plantedAt: farm.plantedAt || null,
    boundary: validBoundary(farm.boundary) ? farm.boundary : null,
  };
}

const MAX_BOUNDARY_POINTS = 500;

// A field edge: 3 to 500 [latitude, longitude] corners.
function validBoundary(boundary) {
  return (
    Array.isArray(boundary) &&
    boundary.length >= 3 &&
    boundary.length <= MAX_BOUNDARY_POINTS &&
    boundary.every((p) => Array.isArray(p) && p.length === 2 && isNumber(p[0]) && isNumber(p[1]) && Math.abs(p[0]) <= 90 && Math.abs(p[1]) <= 180)
  );
}

// Field location for forecasts: explicit query, then the farm profile, then the robot's last position.
async function resolveLocation({ query = {}, user }) {
  const latitude = Number.parseFloat(query.latitude);
  const longitude = Number.parseFloat(query.longitude);
  if (Number.isFinite(latitude) && Number.isFinite(longitude) && Math.abs(latitude) <= 90 && Math.abs(longitude) <= 180) {
    return { latitude, longitude, source: 'query' };
  }
  const stored = await User.findById(user._id).select('farm').lean();
  const farm = farmData(stored?.farm);
  if (farm) return { latitude: farm.latitude, longitude: farm.longitude, source: 'farm' };
  const latest = await RobotData.findOne().sort({ createdAt: -1 }).select('location').lean();
  if (latest) return { ...latest.location, source: 'robot' };
  return { ...DEFAULT_LOCATION, source: 'default' };
}

async function buildForecast(location) {
  const weather = await getForecast(location.latitude, location.longitude);
  const { days, headline } = assessForecast(weather.hourly, { fromDate: weather.today });
  const daily = new Map(weather.daily.map((day) => [day.date, day]));
  return {
    location: { ...location, timezone: weather.timezone },
    today: weather.today,
    headline,
    days: days.map((day) => ({ ...day, weather: { ...day.weather, ...daily.get(day.date), date: undefined } })),
  };
}

module.exports = { isNumber, farmData, validBoundary, resolveLocation, buildForecast };
