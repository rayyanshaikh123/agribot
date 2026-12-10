const assert = require('node:assert/strict');
const test = require('node:test');

const { runAgent, systemPrompt, plainReply, TOOL_SPECS } = require('../src/services/assistant');
const { treatmentPlan } = require('../src/data/treatments');

// A scripted stand-in for the LLM: returns the queued replies in order and records each request.
function fakeChat(replies) {
  const requests = [];
  const chat = async (request) => {
    requests.push(structuredClone(request));
    const message = replies.shift();
    if (!message) throw new Error('fake chat ran out of replies');
    return { message, model: 'fake-model' };
  };
  return { chat, requests };
}

const call = (id, name, args) => ({ id, type: 'function', function: { name, arguments: typeof args === 'string' ? args : JSON.stringify(args) } });

test('runs requested tools, feeds results back and returns the final answer', async () => {
  const seen = [];
  const toolbox = {
    get_farm_profile: async () => { seen.push('farm'); return { areaAcres: 2 }; },
    get_treatment: async ({ disease }) => { seen.push(disease); return treatmentPlan(disease, 2); },
  };
  const { chat, requests } = fakeChat([
    { content: null, tool_calls: [call('a', 'get_farm_profile', {}), call('b', 'get_treatment', { disease: 'Late Blight' })] },
    { content: '  Spray Cyazofamid 34.5% SC at 80 ml per acre (TNAU).  ' },
  ]);
  const result = await runAgent({ messages: [{ role: 'user', content: 'What do I spray?' }], toolbox, chat, today: '2026-10-20' });

  assert.equal(result.reply, 'Spray Cyazofamid 34.5% SC at 80 ml per acre (TNAU).');
  assert.deepEqual(result.tools, ['get_farm_profile', 'get_treatment']);
  assert.deepEqual(seen, ['farm', 'Late Blight']);
  const second = requests[1].messages;
  const toolMsgs = second.filter((m) => m.role === 'tool');
  assert.equal(toolMsgs.length, 2);
  assert.equal(toolMsgs[0].tool_call_id, 'a');
  assert.match(toolMsgs[1].content, /160 ml for 2 acres/, 'dose scaled to the farm area');
  assert.deepEqual(requests[0].tools, TOOL_SPECS);
});

test('bad tool arguments and unknown tools come back as errors, not crashes', async () => {
  const { chat, requests } = fakeChat([
    { content: null, tool_calls: [call('x', 'get_treatment', '{not json'), call('y', 'launch_rocket', {})] },
    { content: 'Sorry, let me answer from what I know.' },
  ]);
  const result = await runAgent({ messages: [{ role: 'user', content: 'hi' }], toolbox: { get_treatment: async () => ({}) }, chat });
  const tools = requests[1].messages.filter((m) => m.role === 'tool').map((m) => JSON.parse(m.content));
  assert.deepEqual(tools, [{ error: 'Arguments were not valid JSON.' }, { error: 'Unknown tool launch_rocket.' }]);
  assert.equal(result.reply, 'Sorry, let me answer from what I know.');
});

test('a throwing tool reports its error to the model', async () => {
  const { chat, requests } = fakeChat([
    { content: null, tool_calls: [call('w', 'get_disease_forecast', {})] },
    { content: 'Weather is unavailable right now.' },
  ]);
  await runAgent({ messages: [{ role: 'user', content: 'rain?' }], toolbox: { get_disease_forecast: async () => { throw new Error('offline'); } }, chat });
  assert.deepEqual(JSON.parse(requests[1].messages.at(-1).content), { error: 'offline' });
});

test('stops looping after the step limit and asks for a final answer without tools', async () => {
  const loop = { content: null, tool_calls: [call('l', 'get_farm_profile', {})] };
  const { chat, requests } = fakeChat([loop, loop, loop, loop, { content: 'Final.' }]);
  const result = await runAgent({ messages: [{ role: 'user', content: 'hi' }], toolbox: { get_farm_profile: async () => ({}) }, chat });
  assert.equal(result.reply, 'Final.');
  assert.equal(requests.length, 5);
  assert.equal(requests[4].tools, undefined);
});

test('system prompt carries the language, the date and the scan', () => {
  const prompt = systemPrompt({ lang: 'mr', today: '2026-10-20', scan: { label: 'Early Blight', status: 'disease', confidence: 0.91, severity: 18.4 } });
  assert.match(prompt, /Marathi/);
  assert.match(prompt, /2026-10-20/);
  assert.match(prompt, /Early Blight/);
  assert.match(prompt, /91%/);
  assert.match(prompt, /18% of the leaf/);
  assert.match(systemPrompt({ lang: 'xx', today: 'd' }), /English/, 'unknown language falls back to English');
  assert.match(prompt, /English name in brackets/, 'Marathi answers keep the English disease name once');
  assert.doesNotMatch(systemPrompt({ lang: 'en', today: 'd' }), /brackets/, 'English answers do not repeat the name in brackets');
});

test('treatment plans quote TNAU doses and scale per-acre ones', () => {
  const plan = treatmentPlan('early blight', 2.5);
  assert.equal(plan.disease, 'Early Blight');
  const azoxy = plan.chemical.find((c) => c.product === 'Azoxystrobin 23% SC');
  assert.equal(azoxy.dose, '200 ml per acre');
  assert.equal(azoxy.totalForField, '500 ml for 2.5 acres');
  assert.match(plan.source, /tnau/i);
  assert.ok(plan.safety.length > 0);
  assert.equal(treatmentPlan('Healthy').chemical.length, 0);
  assert.equal(treatmentPlan('Powdery Mildew'), null);
  assert.equal(treatmentPlan('Late Blight').chemical[0].totalForField, undefined, 'no area, no total');
});

test('replies lose markdown but keep numbered steps and line breaks', () => {
  const raw = '## उपचार\n\n1. **“Cyazofamid 34.5% SC: 80 ml प्रति एकर”** हे TNAU शिफारस आहे.  \n* gloves and mask\n2. Follow the label.';
  assert.equal(plainReply(raw), 'उपचार\n\n1. “Cyazofamid 34.5% SC: 80 ml प्रति एकर” हे TNAU शिफारस आहे.\n- gloves and mask\n2. Follow the label.');
  assert.equal(plainReply('Thiamethoxam 25 WG: 540 g for 2.7 acres'), 'Thiamethoxam 25 WG: 540 g for 2.7 acres', 'doses are untouched');
  assert.equal(plainReply(null), '');
});
