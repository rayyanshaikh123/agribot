// Provider-agnostic chat client. Groq, Gemini and Ollama all speak the OpenAI
// chat-completions protocol, so one client covers every free option.
const PROVIDERS = {
  groq: {
    baseUrl: 'https://api.groq.com/openai/v1',
    keyEnv: 'GROQ_API_KEY',
    // Free-tier rate limits are per model, so falling back across models adds headroom.
    // Qwen follows instructions best but is a preview model; gpt-oss is production.
    model: 'qwen/qwen3.8-27b',
    fallbackModels: ['openai/gpt-oss-120b', 'openai/gpt-oss-20b'],
  },
  gemini: {
    baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai',
    keyEnv: 'GEMINI_API_KEY',
    model: 'gemini-2.5-flash',
    fallbackModels: ['gemini-2.5-flash-lite'],
  },
  ollama: {
    baseUrl: 'http://127.0.0.1:11434/v1', // fully local, no key
    keyEnv: null,
    model: 'qwen2.5:7b',
    fallbackModels: [],
  },
};

class LlmError extends Error {
  constructor(message, status, code = null) {
    super(message);
    this.status = status;
    this.code = code; // the provider's error code, e.g. Groq's tool_use_failed
  }
}

// Worth trying the next model: rate-limited (429), withdrawn (404), the provider's side failed
// (5xx, timeouts), or the model wrote a tool call the provider could not parse (Groq answers
// 400 tool_use_failed; another model usually gets it right). A bad key or request is not retried.
function tryNextModel(error) {
  return [429, 404].includes(error.status) || error.status >= 500 || (error.status === 400 && error.code === 'tool_use_failed');
}

function config() {
  const name = (process.env.LLM_PROVIDER || 'groq').toLowerCase();
  const preset = PROVIDERS[name];
  if (!preset) throw new LlmError(`Unknown LLM_PROVIDER "${name}". Use one of: ${Object.keys(PROVIDERS).join(', ')}.`);
  return {
    provider: name,
    baseUrl: (process.env.LLM_BASE_URL || preset.baseUrl).replace(/\/$/, ''),
    apiKey: process.env.LLM_API_KEY || (preset.keyEnv ? process.env[preset.keyEnv] : '') || '',
    keyEnv: preset.keyEnv,
    model: process.env.LLM_MODEL || preset.model,
    fallbackModels: process.env.LLM_FALLBACK_MODELS != null
      ? process.env.LLM_FALLBACK_MODELS.split(',').map((m) => m.trim()).filter(Boolean)
      : preset.fallbackModels,
  };
}

function status() {
  try {
    const c = config();
    const ready = !c.keyEnv || Boolean(c.apiKey);
    return { provider: c.provider, model: c.model, ready, ...(ready ? {} : { reason: `Set ${c.keyEnv} in backend/.env.` }) };
  } catch (error) {
    return { provider: process.env.LLM_PROVIDER, ready: false, reason: error.message };
  }
}

async function request(c, model, body) {
  const headers = { 'Content-Type': 'application/json' };
  if (c.apiKey) headers.Authorization = `Bearer ${c.apiKey}`;
  // Reasoning models think before answering; keep it brief to save time and free-tier tokens.
  const extra = model.startsWith('openai/gpt-oss') ? { reasoning_effort: 'low' } : {};
  let response;
  try {
    response = await fetch(`${c.baseUrl}/chat/completions`, {
      method: 'POST',
      headers,
      body: JSON.stringify({ ...body, ...extra, model }),
      signal: AbortSignal.timeout(45000),
    });
  } catch (error) {
    throw new LlmError(`AI service unreachable: ${error.cause?.code || error.message}`, 503);
  }
  const text = await response.text();
  let json = null;
  try {
    json = JSON.parse(text);
  } catch {}
  if (!response.ok) {
    const detail = json?.error?.message || text.slice(0, 200);
    throw new LlmError(`AI service error (HTTP ${response.status}): ${detail}`, response.status, json?.error?.code ?? null);
  }
  const message = json?.choices?.[0]?.message;
  if (!message) throw new LlmError('AI service returned no message.', 502);
  return { message, usage: json.usage ?? null, model };
}

// One chat-completions call. Moves down the fallback models while tryNextModel() says so.
async function chat({ messages, tools, temperature = 0.3, maxTokens = 1500 }) {
  const c = config();
  if (c.keyEnv && !c.apiKey) throw new LlmError(`The assistant is not configured: set ${c.keyEnv} in backend/.env.`, 503);
  const body = { messages, temperature, max_tokens: maxTokens, ...(tools?.length ? { tools, tool_choice: 'auto' } : {}) };
  const models = [c.model, ...c.fallbackModels.filter((m) => m !== c.model)];
  for (const [i, model] of models.entries()) {
    try {
      return await request(c, model, body);
    } catch (error) {
      if (!tryNextModel(error) || i === models.length - 1) throw error;
      console.warn(`[llm] ${model} failed (HTTP ${error.status}${error.code ? ` ${error.code}` : ''}); trying ${models[i + 1]}.`);
    }
  }
}

module.exports = { chat, status, config, LlmError, PROVIDERS };
