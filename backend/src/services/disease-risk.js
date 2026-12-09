// Weather-driven tomato disease risk from an hourly forecast. Pure functions, no I/O.
// Late and early blight use published models; the other two are labelled heuristics.

const LEVELS = ['low', 'medium', 'high'];

function risk(level, reason, basis) {
  return { level, reason, basis };
}

// Groups Open-Meteo hourly arrays ({ time, temperature_2m, relative_humidity_2m, precipitation })
// into per-day summaries. Times are local ISO strings like "2026-10-20T14:00".
function summarizeDays(hourly) {
  const days = new Map();
  hourly.time.forEach((time, i) => {
    const temp = hourly.temperature_2m[i];
    const rh = hourly.relative_humidity_2m[i];
    const rain = hourly.precipitation[i] ?? 0;
    if (typeof temp !== 'number' || typeof rh !== 'number') return;
    const date = time.slice(0, 10);
    const day = days.get(date) ?? { date, hours: 0, temps: [], rhs: [], rainMm: 0, humidHours: 0, wetHours: 0, wetTempSum: 0 };
    day.hours += 1;
    day.temps.push(temp);
    day.rhs.push(rh);
    day.rainMm += rain;
    if (rh >= 90) day.humidHours += 1;
    // Leaf wetness is not forecast directly; very humid or rainy hours stand in for it.
    if (rh >= 90 || rain > 0.1) {
      day.wetHours += 1;
      day.wetTempSum += temp;
    }
    days.set(date, day);
  });

  return [...days.values()].map((day) => ({
    date: day.date,
    hours: day.hours,
    minTemp: Math.min(...day.temps),
    maxTemp: Math.max(...day.temps),
    meanTemp: day.temps.reduce((a, b) => a + b, 0) / day.temps.length,
    meanRh: day.rhs.reduce((a, b) => a + b, 0) / day.rhs.length,
    rainMm: Math.round(day.rainMm * 10) / 10,
    humidHours: day.humidHours,
    wetHours: day.wetHours,
    wetMeanTemp: day.wetHours ? day.wetTempSum / day.wetHours : null,
  }));
}

// Hutton Criteria (UK, 2017): a day qualifies at min temp >= 10 C with >= 6 h of RH >= 90 %.
// Two qualifying days in a row form a Hutton Period, when late blight infection is likely.
function huttonQualifies(day) {
  return day.minTemp >= 10 && day.humidHours >= 6;
}

function lateBlightRisk(day, previousDay) {
  const basis = 'Hutton Criteria';
  if (!huttonQualifies(day)) return risk('low', `${day.humidHours} h above 90 % humidity, minimum ${Math.round(day.minTemp)} °C`, basis);
  if (previousDay && huttonQualifies(previousDay)) return risk('high', 'Second warm, humid day in a row (Hutton Period)', basis);
  return risk('medium', `Warm and humid for ${day.humidHours} h; one more day like this completes a Hutton Period`, basis);
}

// TOMCAST disease severity value (0-4) from leaf-wetness hours and the mean temperature while wet.
const TOMCAST = [
  { min: 13, max: 17, steps: [6, 15, 20] }, // wet hours above each step add one DSV point
  { min: 18, max: 20, steps: [3, 8, 15, 22] },
  { min: 21, max: 25, steps: [2, 5, 12, 20] },
  { min: 26, max: 29, steps: [3, 8, 15, 22] },
];

function tomcastDsv(wetHours, wetMeanTemp) {
  if (wetMeanTemp === null) return 0;
  const t = Math.round(wetMeanTemp);
  const band = TOMCAST.find((row) => t >= row.min && t <= row.max);
  return band ? band.steps.filter((step) => wetHours > step).length : 0;
}

function earlyBlightRisk(day) {
  const dsv = tomcastDsv(day.wetHours, day.wetMeanTemp);
  const level = dsv >= 3 ? 'high' : dsv === 2 ? 'medium' : 'low';
  return { ...risk(level, `Severity value ${dsv}/4 from ${day.wetHours} h of leaf wetness`, 'TOMCAST'), dsv };
}

// Heuristic: Xanthomonas spreads in warm (about 24-30 C), rainy weather through splashing water.
function bacterialSpotRisk(day) {
  const basis = 'Heuristic: warm rain spreads the bacteria';
  const warm = day.maxTemp >= 24 && day.minTemp <= 30;
  if (warm && day.rainMm >= 5) return risk('high', `${day.rainMm} mm rain in warm weather`, basis);
  if (warm && (day.rainMm >= 1 || day.wetHours >= 10)) return risk('medium', 'Warm with some rain or long wet spells', basis);
  return risk('low', warm ? 'Warm but mostly dry' : 'Too cool for fast spread', basis);
}

// Heuristic: whiteflies, which carry the leaf curl virus, multiply in hot, dry weather.
function leafCurlRisk(day) {
  const basis = 'Heuristic: hot, dry weather favours whiteflies';
  const dry = day.rainMm < 1 && day.meanRh < 75;
  if (day.maxTemp >= 30 && dry) return risk('high', `Hot (${Math.round(day.maxTemp)} °C) and dry`, basis);
  if (day.maxTemp >= 27 && dry) return risk('medium', 'Warm and dry', basis);
  return risk('low', day.rainMm >= 1 ? 'Rain keeps whiteflies down' : 'Mild weather', basis);
}

const DISEASES = {
  lateBlight: { label: 'Late Blight', assess: lateBlightRisk },
  earlyBlight: { label: 'Early Blight', assess: earlyBlightRisk },
  bacterialSpot: { label: 'Bacterial Spot', assess: bacterialSpotRisk },
  leafCurl: { label: 'Yellow Leaf Curl Virus', assess: leafCurlRisk },
};

// Builds the per-day forecast. `fromDate` (YYYY-MM-DD) drops earlier days that were only
// fetched as context, e.g. yesterday for the Hutton Criteria, and at most `maxDays` are kept.
function assessForecast(hourly, { fromDate, maxDays = 7 } = {}) {
  const summaries = summarizeDays(hourly).filter((day) => day.hours >= 20); // skip partial days
  const days = summaries.map((day, i) => {
    const risks = {};
    for (const [key, disease] of Object.entries(DISEASES)) risks[key] = disease.assess(day, summaries[i - 1]);
    const worst = Object.entries(risks).reduce((a, b) => (LEVELS.indexOf(b[1].level) > LEVELS.indexOf(a[1].level) ? b : a));
    return {
      date: day.date,
      weather: {
        minTemp: Math.round(day.minTemp * 10) / 10,
        maxTemp: Math.round(day.maxTemp * 10) / 10,
        meanRh: Math.round(day.meanRh),
        rainMm: day.rainMm,
        humidHours: day.humidHours,
        wetHours: day.wetHours,
      },
      risks,
      level: worst[1].level,
      topDisease: worst[1].level === 'low' ? null : DISEASES[worst[0]].label,
    };
  });
  const upcoming = (fromDate ? days.filter((day) => day.date >= fromDate) : days).slice(0, maxDays);
  return { days: upcoming, headline: headline(upcoming) };
}

function headline(days) {
  const firstHigh = days.find((day) => day.level === 'high');
  if (firstHigh) return { level: 'high', date: firstHigh.date, disease: firstHigh.topDisease };
  const firstMedium = days.find((day) => day.level === 'medium');
  if (firstMedium) return { level: 'medium', date: firstMedium.date, disease: firstMedium.topDisease };
  return { level: 'low', date: null, disease: null };
}

module.exports = { DISEASES, summarizeDays, tomcastDsv, huttonQualifies, assessForecast };
