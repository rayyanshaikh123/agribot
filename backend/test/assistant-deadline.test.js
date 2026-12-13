const assert = require('node:assert/strict');
const { EventEmitter, getEventListeners } = require('node:events');
const test = require('node:test');

const deadlineTools = require('../src/services/assistant-deadline');
const { AssistantAbortError, createDeadline, withSignal, ASSISTANT_DEADLINE_MS } = deadlineTools;
const { runAgent } = require('../src/services/assistant');
const llm = require('../src/services/llm');
const User = require('../src/models/User');

// Shorten only this file's route budgets; production keeps the fixed 50-second budget.
const routeScopes = [];
deadlineTools.createDeadline = (options) => {
  const scope = createDeadline({ ...options, timeoutMs: 35 });
  routeScopes.push(scope);
  return scope;
};
const router = require('../src/routes/assistant.routes');
deadlineTools.createDeadline = createDeadline;
const chatHandler = router.stack.find((layer) => layer.route?.path === '/chat').route.stack.at(-1).handle;

const messages = [{ role: 'user', content: 'How big is my field?' }];
const toolCall = (id, name) => ({ id, type: 'function', function: { name, arguments: '{}' } });
const never = () => new Promise(() => {});
const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const goodResponse = () => ({ ok: true, text: async () => JSON.stringify({ choices: [{ message: { content: 'Two acres.' } }] }) });

function modelEnvironment(t) {
  const saved = process.env.LLM_MODELS;
  process.env.LLM_MODELS = 'ollama:first,ollama:second';
  llm._pausedUntil.clear();
  t.after(() => {
    if (saved === undefined) delete process.env.LLM_MODELS;
    else process.env.LLM_MODELS = saved;
    llm._pausedUntil.clear();
  });
}

function requestResponse() {
  const req = Object.assign(new EventEmitter(), { user: { _id: 'farmer' }, body: { messages }, aborted: false });
  const res = Object.assign(new EventEmitter(), {
    destroyed: false, headersSent: false, writableEnded: false, statusCode: 200, body: undefined,
    status(code) { this.statusCode = code; return this; },
    json(body) { this.body = body; this.headersSent = true; this.writableEnded = true; return this; },
  });
  return { req, res };
}

function farmQuery(value) {
  return { select: () => ({ lean: () => value }) };
}

function assertRouteClean(req, res) {
  assert.equal(req.listenerCount('aborted'), 0);
  assert.equal(res.listenerCount('close'), 0);
  assert.equal(getEventListeners(routeScopes.at(-1).signal, 'abort').length, 0);
}

test('the handler budget leaves room inside the app request timeout', () => {
  assert.equal(ASSISTANT_DEADLINE_MS, 50_000);
  assert.ok(ASSISTANT_DEADLINE_MS < 60_000);
});

test('a cancelled operation never starts, and late rejection is observed', async () => {
  const controller = new AbortController();
  const reason = new AssistantAbortError('client_closed');
  controller.abort(reason);
  await assert.rejects(withSignal(controller.signal, () => assert.fail('cancelled work started')), (error) => error === reason);
  assert.equal(getEventListeners(controller.signal, 'abort').length, 0);

  const active = new AbortController();
  let rejectLate;
  const work = withSignal(active.signal, () => new Promise((_, reject) => { rejectLate = reject; }));
  active.abort(reason);
  await assert.rejects(work, (error) => error === reason);
  rejectLate(new Error('database eventually failed'));
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(getEventListeners(active.signal, 'abort').length, 0);
});

test('disposing a deadline clears its timer and parent listeners', async () => {
  const parent = new AbortController();
  const scope = createDeadline({ signal: parent.signal, timeoutMs: 15 });
  assert.equal(getEventListeners(parent.signal, 'abort').length, 1);
  scope.dispose();
  await wait(30);
  assert.equal(scope.signal.aborted, false);
  assert.equal(getEventListeners(parent.signal, 'abort').length, 0);
  assert.equal(getEventListeners(scope.signal, 'abort').length, 0);
});

test('a hung tool exhausts the shared budget without running another tool or model', async () => {
  const scope = createDeadline({ timeoutMs: 25 });
  let chats = 0;
  let secondTool = false;
  try {
    await assert.rejects(runAgent({
      messages, signal: scope.signal,
      chat: async () => {
        chats += 1;
        return { message: { tool_calls: [toolCall('a', 'get_farm_profile'), toolCall('b', 'get_treatment')] } };
      },
      toolbox: {
        get_farm_profile: (_, { signal }) => { assert.equal(signal, scope.signal); return never(); },
        get_treatment: () => { secondTool = true; },
      },
    }), (error) => error.code === 'deadline');
    assert.equal(chats, 1);
    assert.equal(secondTool, false);
  } finally {
    scope.dispose();
  }
  assert.equal(getEventListeners(scope.signal, 'abort').length, 0);
});

test('a normal agent reply preserves its result and leaves no waiting listeners', async () => {
  const controller = new AbortController();
  let chats = 0;
  const result = await runAgent({
    messages, signal: controller.signal,
    chat: async ({ signal }) => {
      assert.equal(signal, controller.signal);
      chats += 1;
      return { model: 'test-model', message: chats === 1 ? { tool_calls: [toolCall('a', 'get_farm_profile')] } : { content: 'Two acres.' } };
    },
    toolbox: { get_farm_profile: async () => ({ areaAcres: 2 }) },
  });
  assert.deepEqual(result, { reply: 'Two acres.', tools: ['get_farm_profile'], model: 'test-model' });
  assert.equal(getEventListeners(controller.signal, 'abort').length, 0);
});

test('an overall deadline aborts a hung provider without fallback or model cooldown', async (t) => {
  modelEnvironment(t);
  const scope = createDeadline({ timeoutMs: 25 });
  const attempts = [];
  t.mock.method(global, 'fetch', (_, options) => {
    attempts.push(options);
    return never(); // Intentionally ignores abort; the deadline must still return.
  });
  try {
    await assert.rejects(llm.chat({ messages, signal: scope.signal }), (error) => error.code === 'deadline');
    assert.equal(attempts.length, 1);
    assert.equal(attempts[0].signal.aborted, true);
    assert.equal(llm._pausedUntil.size, 0);
  } finally {
    scope.dispose();
  }
  assert.equal(getEventListeners(scope.signal, 'abort').length, 0);
});

test('a cancelled streaming body stops fallback, including after headers arrived', async (t) => {
  modelEnvironment(t);
  const controller = new AbortController();
  let attempts = 0;
  let providerSignal;
  t.mock.method(global, 'fetch', async (_, options) => {
    attempts += 1;
    providerSignal = options.signal;
    return { ok: true, text: () => { controller.abort(new AssistantAbortError('client_closed')); return never(); } };
  });
  await assert.rejects(llm.chat({ messages, signal: controller.signal }), (error) => error.code === 'client_closed');
  assert.equal(attempts, 1);
  assert.equal(providerSignal.aborted, true);
  assert.equal(llm._pausedUntil.size, 0);
  assert.equal(getEventListeners(controller.signal, 'abort').length, 0);
});

test('a per-model body timeout still falls back when the overall request is active', async (t) => {
  modelEnvironment(t);
  const saved = llm._timeouts.next;
  llm._timeouts.next = 20;
  t.after(() => { llm._timeouts.next = saved; });
  const controller = new AbortController();
  const attempts = [];
  t.mock.method(global, 'fetch', async (_, options) => {
    attempts.push(options.signal);
    return attempts.length === 1 ? { ok: true, text: never } : goodResponse();
  });
  const result = await llm.chat({ messages, signal: controller.signal });
  assert.equal(result.model, 'second');
  assert.equal(attempts.length, 2);
  assert.equal(attempts[0].aborted, true);
  assert.equal(controller.signal.aborted, false);
  assert.ok(llm._pausedUntil.has('ollama:first'));
  assert.equal(getEventListeners(controller.signal, 'abort').length, 0);
});

test('an already disconnected request starts no provider call', async (t) => {
  modelEnvironment(t);
  const controller = new AbortController();
  controller.abort(new AssistantAbortError('client_closed'));
  t.mock.method(global, 'fetch', () => assert.fail('provider should not start'));
  await assert.rejects(llm.chat({ messages, signal: controller.signal }), (error) => error.code === 'client_closed');
});

test('route returns JSON 504 when its profile query hangs and removes listeners', async (t) => {
  t.mock.method(User, 'findById', () => farmQuery(never()));
  t.mock.method(llm, 'chat', () => assert.fail('model must not start after a database timeout'));
  const { req, res } = requestResponse();
  await chatHandler(req, res);
  assert.equal(res.statusCode, 504);
  assert.equal(res.body.success, false);
  assert.match(res.body.message, /took too long/);
  assertRouteClean(req, res);
});

test('route disconnect cancels waiting work without writing an error response', async (t) => {
  t.mock.method(User, 'findById', () => farmQuery(never()));
  const { req, res } = requestResponse();
  const waiting = chatHandler(req, res);
  res.destroyed = true;
  res.emit('close');
  await waiting;
  assert.equal(res.body, undefined);
  assert.equal(routeScopes.at(-1).signal.reason.code, 'client_closed');
  assertRouteClean(req, res);
});

test('route normal success keeps the existing response envelope and clears budget', async (t) => {
  t.mock.method(User, 'findById', () => farmQuery(Promise.resolve({ farm: null })));
  t.mock.method(llm, 'chat', async () => ({ message: { content: 'Please set your field.' }, model: 'fake-model' }));
  const { req, res } = requestResponse();
  await chatHandler(req, res);
  assert.deepEqual(res.body, { success: true, data: { reply: 'Please set your field.', tools: [], model: 'fake-model' } });
  assert.equal(res.statusCode, 200);
  assert.equal(routeScopes.at(-1).signal.aborted, false);
  assertRouteClean(req, res);
  await wait(45);
  assert.equal(routeScopes.at(-1).signal.aborted, false, 'successful response disposed the timer');
});
