const assert = require('node:assert/strict');
const http = require('node:http');
const test = require('node:test');

const llm = require('../src/services/llm');
const { compactTreatment } = require('../src/services/assistant');
const { treatmentPlan } = require('../src/data/treatments');

// A local OpenAI-compatible server: answers per model with a scripted reply. A number is the
// HTTP status ("400:code" adds the provider's error code); "empty" is a 200 with no answer;
// "tool" asks for a tool call, tagged with a Gemini-style thought signature; "slow" hangs.
async function fakeServer(replyByModel) {
  const seen = [];
  const bodies = [];
  const server = http.createServer((req, res) => {
    let body = '';
    req.on('data', (chunk) => { body += chunk; });
    req.on('end', () => {
      const parsed = JSON.parse(body);
      seen.push(parsed.model);
      bodies.push(parsed);
      const reply = String(replyByModel[parsed.model] ?? 404);
      if (reply === 'slow') return setTimeout(() => res.end(), 2000); // never answers in time
      const [status, code] = ['empty', 'tool'].includes(reply) ? ['200'] : reply.split(':');
      res.writeHead(Number(status), { 'Content-Type': 'application/json' });
      const toolCall = { id: 'call_1', type: 'function', function: { name: 'get_farm_profile', arguments: '{}' }, extra_content: { google: { thought_signature: 'sig' } } };
      res.end(JSON.stringify(status !== '200'
        ? { error: { message: `status ${status} for ${parsed.model}`, ...(code ? { code } : {}) } }
        : { choices: [{
          finish_reason: reply === 'empty' ? 'MALFORMED_FUNCTION_CALL' : 'stop',
          message: reply === 'empty' ? { role: 'assistant', content: null }
            : reply === 'tool' ? { role: 'assistant', content: null, tool_calls: [toolCall] }
              : { role: 'assistant', content: `hello from ${parsed.model}` },
        }], usage: { total_tokens: 7 } }));
    });
  });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  return { url: `http://127.0.0.1:${server.address().port}`, seen, bodies, close: () => server.close() };
}

// Sets env vars for one test ('' clears one) and forgets rate-limit pauses from earlier tests.
function useEnv(vars) {
  const saved = {};
  for (const [k, v] of Object.entries(vars)) { saved[k] = process.env[k]; process.env[k] = v; }
  llm._pausedUntil.clear();
  return () => {
    for (const [k, v] of Object.entries(saved)) { if (v === undefined) delete process.env[k]; else process.env[k] = v; }
    llm._pausedUntil.clear();
  };
}

const hi = [{ role: 'user', content: 'hi' }];

test('Gemini answers first and Groq gpt-oss is the backup; a provider without a key is skipped', () => {
  let restore = useEnv({ LLM_MODELS: '', GEMINI_API_KEY: 'g', GROQ_API_KEY: 'q' });
  try {
    const s = llm.status();
    assert.equal(s.ready, true);
    assert.equal(s.provider, 'gemini');
    assert.equal(s.models[0].startsWith('gemini:'), true);
    assert.deepEqual(s.models.slice(1), ['groq:openai/gpt-oss-120b', 'groq:openai/gpt-oss-20b']);
  } finally {
    restore();
  }
  restore = useEnv({ LLM_MODELS: '', GEMINI_API_KEY: '', GROQ_API_KEY: 'q' });
  try {
    assert.deepEqual(llm.status().models, ['groq:openai/gpt-oss-120b', 'groq:openai/gpt-oss-20b']);
  } finally {
    restore();
  }
});

test('falls back down the list on 429, 404, 5xx, an unparsable tool call and an empty answer', async () => {
  const server = await fakeServer({ a: 429, b: 404, c: '400:tool_use_failed', d: 503, e: 'empty', f: 200 });
  const restore = useEnv({ LLM_MODELS: 'ollama:a, ollama:b,ollama:c,ollama:d,ollama:e,ollama:f', OLLAMA_BASE_URL: server.url });
  try {
    const r = await llm.chat({ messages: hi });
    assert.equal(r.message.content, 'hello from f');
    assert.equal(r.model, 'f');
    assert.deepEqual(server.seen, ['a', 'b', 'c', 'd', 'e', 'f']);
  } finally {
    restore();
    server.close();
  }
});

test('a rate-limited model is skipped for a while, then tried again', async () => {
  const server = await fakeServer({ flash: 429, oss: 200 });
  const restore = useEnv({ LLM_MODELS: 'gemini:flash,groq:oss', GEMINI_API_KEY: 'g', GROQ_API_KEY: 'q', GEMINI_BASE_URL: server.url, GROQ_BASE_URL: server.url });
  try {
    assert.equal((await llm.chat({ messages: hi })).provider, 'groq');
    assert.equal((await llm.chat({ messages: hi })).provider, 'groq');
    assert.deepEqual(server.seen, ['flash', 'oss', 'oss'], 'the second question goes straight to Groq');
    assert.ok(llm._pausedUntil.get('gemini:flash') < Date.now() + 61 * 1000, 'a rate limit pauses for about a minute');
    llm._pausedUntil.set('gemini:flash', Date.now() - 1);
    await llm.chat({ messages: hi });
    assert.equal(server.seen.at(-2), 'flash', 'after the pause Gemini is tried again');
  } finally {
    restore();
    server.close();
  }
});

test('thought signatures go back to Gemini only, and an answer that moved to Groq stays there', async () => {
  const server = await fakeServer({ flash: 'tool', oss: 200 });
  const restore = useEnv({ LLM_MODELS: 'gemini:flash,groq:oss', GEMINI_API_KEY: 'g', GROQ_API_KEY: 'q', GEMINI_BASE_URL: server.url, GROQ_BASE_URL: server.url });
  try {
    const first = await llm.chat({ messages: hi, tools: [{ type: 'function', function: { name: 'get_farm_profile', parameters: {} } }] });
    const call = first.message.tool_calls[0];
    assert.equal(call.via, 'gemini');
    const convo = [...hi, { role: 'assistant', content: null, tool_calls: [call] }, { role: 'tool', tool_call_id: call.id, content: '{}' }];

    // Back to Gemini: the signature is kept, our own note is not sent.
    await llm.chat({ messages: convo });
    const toGemini = server.bodies.at(-1).messages[1].tool_calls[0];
    assert.deepEqual(toGemini.extra_content, { google: { thought_signature: 'sig' } });
    assert.equal('via' in toGemini, false);

    // To Groq (Gemini rate-limited): neither field is sent.
    const toGroq = llm.messagesFor('groq', convo)[1].tool_calls[0];
    assert.deepEqual(Object.keys(toGroq).sort(), ['function', 'id', 'type']);

    // A tool call Groq wrote keeps the rest of that answer on Groq.
    const groqConvo = [...hi, { role: 'assistant', content: null, tool_calls: [{ ...call, via: 'groq', extra_content: undefined }] }, { role: 'tool', tool_call_id: call.id, content: '{}' }];
    const r = await llm.chat({ messages: groqConvo });
    assert.equal(r.provider, 'groq');
    assert.equal(server.seen.at(-1), 'oss');
  } finally {
    restore();
    server.close();
  }
});

test('a model that hangs is given up on and paused, but the last one gets the long timeout', async () => {
  const server = await fakeServer({ flash: 'slow', oss: 200 });
  const restore = useEnv({ LLM_MODELS: 'gemini:flash,groq:oss', GEMINI_API_KEY: 'g', GROQ_API_KEY: 'q', GEMINI_BASE_URL: server.url, GROQ_BASE_URL: server.url });
  const saved = { ...llm._timeouts };
  llm._timeouts.next = 150;
  try {
    const t = Date.now();
    assert.equal((await llm.chat({ messages: hi })).provider, 'groq');
    assert.ok(Date.now() - t < 1500, 'did not wait for the stuck model');
    assert.ok(llm._pausedUntil.get('gemini:flash') > Date.now() + 4 * 60 * 1000, 'the stuck model is paused for minutes');
    assert.equal(llm._timeouts.last, saved.last);
  } finally {
    Object.assign(llm._timeouts, saved);
    restore();
    server.close();
  }
});

test('a bad key or request is not retried, and the last error surfaces', async () => {
  const server = await fakeServer({ a: 401, b: 200, d: 400 });
  const restore = useEnv({ LLM_MODELS: 'ollama:a,ollama:b', OLLAMA_BASE_URL: server.url });
  try {
    await assert.rejects(llm.chat({ messages: hi }), (e) => e instanceof llm.LlmError && e.status === 401);
    assert.deepEqual(server.seen, ['a']);
    process.env.LLM_MODELS = 'ollama:d,ollama:b';
    await assert.rejects(llm.chat({ messages: hi }), (e) => e.status === 400 && e.code === null);
    assert.deepEqual(server.seen, ['a', 'd']);
    process.env.LLM_MODELS = 'ollama:x,ollama:y';
    await assert.rejects(llm.chat({ messages: hi }), (e) => e.status === 404 && /y/.test(e.message));
  } finally {
    restore();
    server.close();
  }
});

test('missing keys and a bad model list are reported before any request', async () => {
  let restore = useEnv({ LLM_MODELS: '', GEMINI_API_KEY: '', GROQ_API_KEY: '' });
  try {
    assert.equal(llm.status().ready, false);
    assert.match(llm.status().reason, /GEMINI_API_KEY or GROQ_API_KEY/);
    await assert.rejects(llm.chat({ messages: hi }), (e) => e.status === 503 && /^The assistant is not configured/.test(e.message));
  } finally {
    restore();
  }
  restore = useEnv({ LLM_MODELS: 'openai/gpt-oss-120b' });
  try {
    assert.match(llm.status().reason, /must be provider:model/);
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
