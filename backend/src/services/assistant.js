// "Ask AgriBot": a tool-using agronomy assistant. The model decides which tools to call;
// tools read real data (farm, forecast, TNAU treatments, scans, robot readings).
const Detection = require('../models/Detection');
const RobotData = require('../models/RobotData');
const { TREATMENTS, treatmentPlan } = require('../data/treatments');
const { buildForecast, farmData, resolveLocation } = require('./farm');
const { visibleTo } = require('./detections');
const { throwIfAborted, withSignal } = require('./assistant-deadline');

const LANGUAGES = { en: 'English', hi: 'Hindi (Devanagari script)', mr: 'Marathi (Devanagari script)' };
const MAX_STEPS = 4;
const DISEASE_NAMES = Object.keys(TREATMENTS).filter((name) => name !== 'Healthy');

function tool(name, description, properties = {}, required = []) {
  return { type: 'function', function: { name, description, parameters: { type: 'object', properties, required } } };
}

// Kept short: tool specs and the prompt are re-sent on every model call and count
// against the free tier's tokens-per-minute limit.
const TOOL_SPECS = [
  tool('get_farm_profile', "Farmer's field: location, acres, planting date, crop age."),
  tool('get_disease_forecast', '7-day weather and disease risk for the farm, with reasons.', {
    days: { type: 'integer', description: '1-7, default 7' },
  }),
  tool('get_treatment', 'TNAU treatment for a disease: field steps and products with doses for this farm. The only source of product names and doses.', {
    disease: { type: 'string', enum: DISEASE_NAMES },
  }, ['disease']),
  tool('get_recent_scans', 'Past leaf scans (history only).', { limit: { type: 'integer', description: '1-10, default 5' } }),
  tool('get_field_readings', "Latest soil and weather readings from the AgriBot robot, if any."),
];

function systemPrompt({ lang, scan, today }) {
  const lines = [
    `You are AgriBot, a friendly tomato-farming expert for Indian farmers. Today is ${today}.`,
    `Reply in ${LANGUAGES[lang] ?? LANGUAGES.en}.${LANGUAGES[lang] && lang !== 'en' ? ' Write disease names in that language with the English name in brackets once.' : ''}`,
    'Style: plain text that will be read aloud. No markdown symbols (no *, #, tables). At most 90 words; never mention the word count. Short numbered steps for actions.',
    'Facts: use tools for the farm, weather, scans, readings and treatments. Never guess them.',
    'Doses: product names and doses ONLY from get_treatment, quoted exactly with the total for their field when it is given, saying they are TNAU recommendations. Never state any other number such as water volume, spray interval or plant spacing; say "follow the label" instead.',
    'Spraying: one product at a time, follow the label, wear gloves and a mask. Field hygiene first; spray when a disease is confirmed or risk is high.',
    'Symptoms described in words: match them to these signs, then call get_treatment. If unsure, ask the farmer to scan the leaf with AgriBot Lens.',
    '- Early Blight: brown spots with target-like rings, older lower leaves first',
    '- Late Blight: fast-spreading water-soaked patches, white mould under leaves',
    '- Bacterial Spot: small dark spots with a yellow halo',
    '- Yellow Leaf Curl Virus: leaves curl upward and turn yellow, plant stunted',
    'Past scans are history, not the leaf being asked about. When a risk is high, give preventive steps from get_treatment.',
    'Only discuss farming; politely decline other topics.',
  ];
  if (scan) {
    const parts = [`${scan.label} (${scan.status})`, `${Math.round(scan.confidence * 100)}% confident`];
    if (typeof scan.severity === 'number') parts.push(`about ${Math.round(scan.severity)}% of the leaf affected (estimate)`);
    lines.push(
      `Current leaf, just scanned with AgriBot Lens: ${parts.join(', ')}. This is the leaf they are asking about; do not look it up.`,
      'Explain it and what to do. If confidence is below 50% or no leaf was found, ask for a clear close-up in daylight.',
    );
  }
  return lines.join('\n');
}

// One line per item keeps tool results small.
function compactTreatment(plan) {
  if (!plan) return null;
  const product = (p) => `${p.product}: ${p.dose}${p.totalForField ? ` (${p.totalForField})` : ''}`;
  return {
    disease: plan.disease,
    cause: plan.pathogen,
    fieldSteps: plan.cultural,
    biological: plan.biological.map(product),
    chooseOneProduct: plan.chemical.map(product),
    ...(plan.chemical.length ? { safety: 'Follow the label; rotate products; gloves and mask; respect the pre-harvest interval.' } : {}),
    source: plan.source ? 'TNAU' : null,
  };
}

async function runTool(toolbox, call, signal) {
  throwIfAborted(signal);
  const name = call.function?.name;
  const run = toolbox[name];
  if (!run) return { error: `Unknown tool ${name}.` };
  let args = {};
  try {
    args = call.function.arguments ? JSON.parse(call.function.arguments) : {};
  } catch {
    return { error: 'Arguments were not valid JSON.' };
  }
  try {
    return await withSignal(signal, () => run(args ?? {}, { signal }));
  } catch (error) {
    throwIfAborted(signal);
    return { error: error.message };
  }
}

// The app shows replies as plain text and reads them aloud: drop the markdown the model
// sometimes writes anyway (bold, headings, bullets), keeping numbered steps and line breaks.
function plainReply(text) {
  return (text ?? '')
    .replace(/\*\*|__/g, '')
    .replace(/^\s{0,3}#{1,6}\s+/gm, '')
    .replace(/^\s*[*-]\s+/gm, '- ')
    .replace(/[ \t]+$/gm, '')
    .trim();
}

// The agent loop. `chat` is llm.chat (or a fake in tests); `toolbox` maps tool names to functions.
async function runAgent({ messages, lang = 'en', scan = null, toolbox, chat, signal, today = new Date().toISOString().slice(0, 10) }) {
  const convo = [{ role: 'system', content: systemPrompt({ lang, scan, today }) }, ...messages];
  const used = [];
  for (let step = 0; step < MAX_STEPS; step += 1) {
    const { message, model } = await withSignal(signal, () => chat({ messages: convo, tools: TOOL_SPECS, ...(signal ? { signal } : {}) }));
    const calls = message.tool_calls ?? [];
    if (!calls.length) return { reply: plainReply(message.content), tools: used, model };
    convo.push({ role: 'assistant', content: message.content ?? null, tool_calls: calls });
    for (const call of calls) {
      used.push(call.function?.name);
      convo.push({ role: 'tool', tool_call_id: call.id, content: JSON.stringify(await runTool(toolbox, call, signal)) });
    }
  }
  // Out of tool steps: answer with what has been gathered.
  const { message, model } = await withSignal(signal, () => chat({ messages: convo, ...(signal ? { signal } : {}) }));
  return { reply: plainReply(message.content), tools: used, model };
}

function clampInt(value, min, max, fallback) {
  const n = Number.parseInt(value, 10);
  return Number.isFinite(n) ? Math.min(Math.max(n, min), max) : fallback;
}

// Tools backed by the database, the weather service and the TNAU table, for one farmer.
function createToolbox(user) {
  const farm = farmData(user.farm);
  return {
    get_farm_profile: async () => {
      if (!farm) return { farm: null, hint: 'No field set yet. The farmer can set it in the app under Field > Farm profile.' };
      const cropAgeDays = farm.plantedAt ? Math.floor((Date.now() - new Date(farm.plantedAt)) / 86400e3) : null;
      return { ...farm, cropAgeDays };
    },
    get_disease_forecast: async ({ days }) => {
      const forecast = await buildForecast(await resolveLocation({ query: {}, user }));
      const names = { lateBlight: 'Late Blight', earlyBlight: 'Early Blight', bacterialSpot: 'Bacterial Spot', leafCurl: 'Yellow Leaf Curl Virus' };
      return {
        headline: forecast.headline,
        days: forecast.days.slice(0, clampInt(days, 1, 7, 7)).map((day) => {
          const w = day.weather;
          const risks = Object.entries(day.risks).filter(([, r]) => r.level !== 'low').map(([key, r]) => `${names[key]} ${r.level} (${r.reason})`);
          return `${day.date}: ${w.minTemp}-${w.maxTemp} C, rain ${w.rainMm} mm${w.rainChance != null ? ` (${w.rainChance}% chance)` : ''}; ${risks.length ? risks.join('; ') : 'all risks low'}`;
        }),
      };
    },
    get_treatment: async ({ disease }) => compactTreatment(treatmentPlan(disease, farm?.areaAcres)) ?? { error: `No treatment data for "${disease}".` },
    get_recent_scans: async ({ limit }) => {
      const scans = await Detection.find(visibleTo(user._id)).sort({ createdAt: -1 }).limit(clampInt(limit, 1, 10, 5)).select('summary source createdAt').lean();
      return scans.map((s) => `${s.createdAt.toISOString().slice(0, 16)} ${s.summary.label} ${Math.round(s.summary.confidence * 100)}% (${s.source})`);
    },
    get_field_readings: async () => {
      const latest = await RobotData.findOne().sort({ createdAt: -1 }).lean();
      if (!latest) return { readings: null, note: 'The robot has not reported any readings.' };
      const ageHours = (Date.now() - latest.createdAt) / 3600e3;
      const simulated = /\bdemo\b|\bsimulated\b/i.test(latest.robot?.status ?? '');
      const notes = [
        ...(simulated ? ['These are simulated demo readings, not physical measurements. Tell the farmer they are sample values.'] : []),
        ...(ageHours > 6 ? [`These readings are ${Math.round(ageHours)} hours old.`] : []),
      ];
      return {
        ...latest.sensors,
        updated: latest.createdAt,
        source: simulated ? 'simulated' : 'robot',
        ...(notes.length ? { note: notes.join(' ') } : {}),
      };
    },
  };
}

module.exports = { runAgent, createToolbox, systemPrompt, compactTreatment, plainReply, TOOL_SPECS, LANGUAGES };
