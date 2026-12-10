const assert = require('node:assert/strict');
const http = require('node:http');
const test = require('node:test');

const llm = require('../src/services/llm');
const { compactTreatment } = require('../src/services/assistant');
const { treatmentPlan } = require('../src/data/treatments');

// A local OpenAI-compatible server: answers per model with a scripted status.
async function fakeServer(statusByModel) {
  const seen = [];
  const server = http.createServer((req, res) => {
    let body = '';
    req.on('data', (chunk) => { body += chunk; });
    req.on('end', () => {
      const { model } = JSON.parse(body);
      seen.push(model);
      // A number, or "400:code" for an error with the provider's code.
      const [status, code] = String(statusByModel[model] ?? 404).split(':');
      res.writeHead(Number(status), { 'Content-Type': 'application/json' });
      res.end(JSON.stringify(status === '200'
        ? { choices: [{ message: { role: 'assistant', content: `hello from ${model}` } }], usage: { total_tokens: 7 } }
        : { error: { message: `status ${status} for ${model}`, ...(code ? { code } : {}) } }));
    });
  });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  return { url: `http://127.0.0.1:${server.address().port}`, seen, close: () => server.close() };
}

function useEnv(vars) {
  const saved = {};
  for (const [k, v] of Object.entries(vars)) { saved[k] = process.env[k]; process.env[k] = v; }
  return () => { for (const [k, v] of Object.entries(saved)) { if (v === undefined) delete process.env[k]; else process.env[k] = v; } };
}

test('falls back to the next model on 429 and 404, in order', async () => {
  const server = await fakeServer({ a: 429, b: 404, c: 200 });
  const restore = useEnv({ LLM_PROVIDER: 'ollama', LLM_BASE_URL: server.url, LLM_MODEL: 'a', LLM_FALLBACK_MODELS: 'b, c' });
  try {
    const r = await llm.chat({ messages: [{ role: 'user', content: 'hi' }] });
    assert.equal(r.message.content, 'hello from c');
    assert.equal(r.model, 'c');
    assert.deepEqual(server.seen, ['a', 'b', 'c']);
  } finally {
    restore();
    server.close();
  }
});

test('falls back on a provider failure and on a tool call the provider could not parse', async () => {
  const server = await fakeServer({ a: '400:tool_use_failed', b: 503, c: 200 });
  const restore = useEnv({ LLM_PROVIDER: 'ollama', LLM_BASE_URL: server.url, LLM_MODEL: 'a', LLM_FALLBACK_MODELS: 'b,c' });
  try {
    const r = await llm.chat({ messages: [{ role: 'user', content: 'hi' }] });
    assert.equal(r.model, 'c');
    assert.deepEqual(server.seen, ['a', 'b', 'c']);
  } finally {
    restore();
    server.close();
  }
});

test('a bad key or request is not retried, and the last error surfaces', async () => {
  const server = await fakeServer({ a: 401, b: 200, d: 400 });
  const restore = useEnv({ LLM_PROVIDER: 'ollama', LLM_BASE_URL: server.url, LLM_MODEL: 'a', LLM_FALLBACK_MODELS: 'b' });
  try {
    await assert.rejects(llm.chat({ messages: [] }), (e) => e instanceof llm.LlmError && e.status === 401);
    assert.deepEqual(server.seen, ['a']);
    process.env.LLM_MODEL = 'd';
    await assert.rejects(llm.chat({ messages: [] }), (e) => e.status === 400 && e.code === null);
    assert.deepEqual(server.seen, ['a', 'd']);
    process.env.LLM_MODEL = 'x';
    process.env.LLM_FALLBACK_MODELS = 'y';
    await assert.rejects(llm.chat({ messages: [] }), (e) => e.status === 404 && /y/.test(e.message));
  } finally {
    restore();
    server.close();
  }
});

test('a missing key is reported before any request', async () => {
  const restore = useEnv({ LLM_PROVIDER: 'groq', GROQ_API_KEY: '', LLM_API_KEY: '' });
  try {
    assert.equal(llm.status().ready, false);
    await assert.rejects(llm.chat({ messages: [] }), /GROQ_API_KEY/);
  } finally {
    restore();
  }
});

test('compact treatment keeps every TNAU product on one line with the field total', () => {
  const plan = treatmentPlan('Late Blight', 2);
  const compact = compactTreatment(plan);
  assert.equal(compact.chooseOneProduct.length, plan.chemical.length);
  assert.ok(compact.chooseOneProduct.includes('Cyazofamid 34.5% SC: 80 ml per acre (160 ml for 2 acres)'));
  assert.equal(compact.source, 'TNAU');
  assert.equal(compactTreatment(treatmentPlan('Healthy')).safety, undefined);
  assert.equal(compactTreatment(null), null);
});
