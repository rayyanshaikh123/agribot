// Provider-agnostic chat client. Gemini, Groq and Ollama all speak the OpenAI
// chat-completions protocol, so one client covers every free option.
const { createDeadline, throwIfAborted, withSignal } = require('./assistant-deadline');

const PROVIDERS = {
  gemini: { baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai', keyEnv: 'GEMINI_API_KEY' },
  groq: { baseUrl: 'https://api.groq.com/openai/v1', keyEnv: 'GROQ_API_KEY' },
  ollama: { baseUrl: 'http://127.0.0.1:11434/v1', keyEnv: null }, // fully local, no key
};

// The models to try, in order, as provider:model. Groq's gpt-oss models answer first;
// Gemini is a backup (free-tier limits are per model, so each one adds
// headroom). A provider without a key is skipped. Override with LLM_MODELS, e.g.
// LLM_MODELS=groq:openai/gpt-oss-120b or LLM_MODELS=ollama:qwen2.5:7b.
// gemini-3.5-flash: in December 2026 the Gemini free tier allows 5 requests a minute, and the
// newer 3.8 Flash answered "high demand" (503) far more often; 2.5 Flash is closed to new keys.
const DEFAULT_MODELS = 'groq:openai/gpt-oss-120b,groq:openai/gpt-oss-20b,gemini:gemini-3.5-flash';
// How long to skip a model after it fails: a per-minute rate limit clears within a minute; an
// overloaded or stuck model ("high demand", 5xx, timeouts) usually stays that way for a while.
const PAUSE_AFTER_RATE_LIMIT_MS = 60 * 1000;
const PAUSE_AFTER_OVERLOAD_MS = 5 * 60 * 1000;
const timeouts = {
  next: 8 * 1000, // per try while another model can take over (healthy answers take 1-3 s)
  last: 45 * 1000, // for the last model left
};
const pausedUntil = new Map();

class LlmError extends Error {
  constructor(message, status, code = null) {
    super(message);
    this.status = status;
    this.code = code; // the provider's error code, e.g. Groq's tool_use_failed
  }
}

// Worth trying the next model: rate-limited (429), withdrawn (404), the provider's side failed
// (5xx, timeouts, an empty answer), or the model wrote a tool call the provider could not parse
// (Groq answers 400 tool_use_failed; another model usually gets it right). A bad key or request
// is not retried.
function tryNextModel(error) {
  return [429, 404].includes(error.status) || error.status >= 500 || (error.status === 400 && error.code === 'tool_use_failed');
}

function config() {
  const entries = (process.env.LLM_MODELS || DEFAULT_MODELS).split(',').map((s) => s.trim()).filter(Boolean);
  return entries.map((entry) => {
    const at = entry.indexOf(':');
    const provider = entry.slice(0, Math.max(at, 0)).toLowerCase();
    const model = entry.slice(at + 1);
    const preset = PROVIDERS[provider];
    if (!preset || !model) {
      throw new LlmError(`LLM_MODELS entry "${entry}" must be provider:model, with provider ${Object.keys(PROVIDERS).join(', ')}.`, 500);
    }
    return {
      provider,
      model,
      baseUrl: (process.env[`${provider.toUpperCase()}_BASE_URL`] || preset.baseUrl).replace(/\/$/, ''),
      apiKey: preset.keyEnv ? process.env[preset.keyEnv] || '' : '',
      keyEnv: preset.keyEnv,
    };
  });
}

const usable = (c) => !c.keyEnv || Boolean(c.apiKey);
const label = (c) => `${c.provider}:${c.model}`;

function notConfigured(entries) {
  const keys = [...new Set(entries.map((c) => c.keyEnv).filter(Boolean))];
  return `The assistant is not configured: set ${keys.join(' or ')} in backend/.env.`;
}

function status() {
  try {
    const entries = config();
    const ready = entries.filter(usable);
    if (!ready.length) return { ready: false, models: [], reason: notConfigured(entries) };
    return { ready: true, provider: ready[0].provider, model: ready[0].model, models: ready.map(label) };
  } catch (error) {
    return { ready: false, models: [], reason: error.message };
  }
}

// The conversation as one provider should see it. Gemini 3 tags its tool calls with a thought
// signature (extra_content) that must come back unchanged; other providers reject the field.
// `via` is our own note of which provider wrote a tool call and is never sent.
function messagesFor(provider, messages) {
  return messages.map((m) => {
    if (!m.tool_calls) return m;
    const toolCalls = m.tool_calls.map(({ via, extra_content: extra, ...call }) => (provider === 'gemini' && extra ? { ...call, extra_content: extra } : call));
    return { ...m, tool_calls: toolCalls };
  });
}

// Gemini can only check thought signatures on tool calls it wrote itself, so an answer that
// moved to another provider part-way through stays there.
function wroteToolCallsElsewhere(messages) {
  return messages.some((m) => m.tool_calls?.some((call) => call.via && call.via !== 'gemini'));
}

async function request(c, body, timeoutMs, signal) {
  throwIfAborted(signal);
  const headers = { 'Content-Type': 'application/json' };
  if (c.apiKey) headers.Authorization = `Bearer ${c.apiKey}`;
  // Reasoning models think before answering; keep it brief to save time and free-tier tokens.
  const extra = c.provider === 'gemini' || c.model.startsWith('openai/gpt-oss') ? { reasoning_effort: 'low' } : {};
  const attempt = createDeadline({
    timeoutMs,
    signal,
    reason: new LlmError(`AI service timed out after ${timeoutMs / 1000} s.`, 504, 'timeout'),
  });
  try {
    return await withSignal(attempt.signal, async () => {
      const response = await fetch(`${c.baseUrl}/chat/completions`, {
        method: 'POST',
        headers,
        body: JSON.stringify({ ...body, ...extra, messages: messagesFor(c.provider, body.messages), model: c.model }),
        signal: attempt.signal,
      });
      throwIfAborted(attempt.signal);
      // The same attempt budget covers streaming the body, not just headers.
      const text = await response.text();
      throwIfAborted(attempt.signal);
      let json = null;
      try {
        json = JSON.parse(text);
      } catch {}
      if (!response.ok) {
        const error = (Array.isArray(json) ? json[0] : json)?.error; // Gemini sometimes wraps errors in a list
        const detail = error?.message || text.slice(0, 200);
        throw new LlmError(`AI service error (HTTP ${response.status}): ${detail}`, response.status, typeof error?.code === 'string' ? error.code : null);
      }
      const message = json?.choices?.[0]?.message;
      // An empty answer (Gemini's MALFORMED_FUNCTION_CALL, for one) is the model failing, not the farmer.
      if (!message || (!message.content?.trim() && !message.tool_calls?.length)) {
        throw new LlmError(`AI service returned no answer (${json?.choices?.[0]?.finish_reason ?? 'no message'}).`, 502);
      }
      if (message.tool_calls) message.tool_calls = message.tool_calls.map((call) => ({ ...call, via: c.provider }));
      return { message, usage: json.usage ?? null, model: c.model, provider: c.provider };
    });
  } catch (error) {
    throwIfAborted(signal);
    throwIfAborted(attempt.signal);
    if (error instanceof LlmError) throw error;
    throw new LlmError(`AI service unreachable: ${error.cause?.code || error.message}`, 503);
  } finally {
    attempt.dispose();
  }
}

// One chat-completions call. Moves down the model list while tryNextModel() says so.
async function chat({ messages, tools, temperature = 0.3, maxTokens = 1500, signal }) {
  throwIfAborted(signal);
  const entries = config();
  let models = entries.filter(usable);
  if (!models.length) throw new LlmError(notConfigured(entries), 503);
  if (wroteToolCallsElsewhere(messages)) models = models.filter((c) => c.provider !== 'gemini');
  const now = Date.now();
  const awake = models.filter((c) => !(pausedUntil.get(label(c)) > now));
  if (awake.length) models = awake; // all paused: try them anyway rather than give up
  const body = { messages, temperature, max_tokens: maxTokens, ...(tools?.length ? { tools, tool_choice: 'auto' } : {}) };
  for (const [i, c] of models.entries()) {
    throwIfAborted(signal);
    try {
      return await request(c, body, i === models.length - 1 ? timeouts.last : timeouts.next, signal);
    } catch (error) {
      // An overall deadline/disconnect must never pause models or trigger fallback.
      throwIfAborted(signal);
      if (error.status === 429) pausedUntil.set(label(c), Date.now() + PAUSE_AFTER_RATE_LIMIT_MS);
      else if (error.status >= 500) pausedUntil.set(label(c), Date.now() + PAUSE_AFTER_OVERLOAD_MS);
      if (!tryNextModel(error) || i === models.length - 1) throw error;
      console.warn(`[llm] ${label(c)} failed (HTTP ${error.status}${error.code ? ` ${error.code}` : ''}); trying ${label(models[i + 1])}.`);
    }
  }
}

module.exports = { chat, status, config, LlmError, PROVIDERS, messagesFor, _pausedUntil: pausedUntil, _timeouts: timeouts };
