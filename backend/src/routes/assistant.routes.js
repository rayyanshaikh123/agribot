const express = require('express');

const authenticateToken = require('../middleware/auth.middleware');
const rateLimit = require('../middleware/rate-limit.middleware');
const User = require('../models/User');
const llm = require('../services/llm');
const { LANGUAGES, createToolbox, runAgent } = require('../services/assistant');
const { AssistantAbortError, createDeadline, withSignal } = require('../services/assistant-deadline');

const router = express.Router();
// Protects the free AI quota: 30 questions per IP every 10 minutes.
const assistantLimiter = rateLimit({ windowMs: 10 * 60 * 1000, max: 30, message: 'AgriBot needs a short break. Please ask again in a few minutes.' });
const HISTORY_LIMIT = 16; // most recent messages sent to the model
const MAX_CHARS = 2000;

function sendError(res, status, message) {
  return res.status(status).json({ success: false, message });
}

function validateChat(body) {
  const messages = body?.messages;
  if (!Array.isArray(messages) || !messages.length || messages.length > 60) return 'messages must be a list of 1 to 60 messages.';
  for (const message of messages) {
    if (!['user', 'assistant'].includes(message?.role)) return 'Each message role must be user or assistant.';
    if (typeof message.content !== 'string' || !message.content.trim() || message.content.length > MAX_CHARS) return `Each message needs text up to ${MAX_CHARS} characters.`;
  }
  if (messages.at(-1).role !== 'user') return 'The last message must be from the user.';
  if (body.lang != null && !LANGUAGES[body.lang]) return 'lang must be en, hi or mr.';
  const scan = body.scan;
  if (scan != null) {
    if (typeof scan.label !== 'string' || !['healthy', 'disease', 'none'].includes(scan.status) || typeof scan.confidence !== 'number') return 'scan needs label, status and confidence.';
    if (scan.severity != null && typeof scan.severity !== 'number') return 'scan.severity must be a number.';
  }
  return null;
}

function recentHistory(messages) {
  const recent = messages.slice(-HISTORY_LIMIT).map(({ role, content }) => ({ role, content: content.trim() }));
  while (recent[0]?.role === 'assistant') recent.shift(); // the conversation must open with the farmer
  return recent;
}

router.get('/status', authenticateToken, (req, res) => res.json({ success: true, data: llm.status() }));

router.post('/chat', authenticateToken, assistantLimiter, async (req, res) => {
  const validationError = validateChat(req.body);
  if (validationError) return sendError(res, 400, validationError);
  const { scan } = req.body;
  // Authentication/rate limiting precede this shared budget for DB, tools and AI.
  const deadline = createDeadline();
  const disconnected = () => deadline.abort(new AssistantAbortError('client_closed'));
  const closed = () => { if (!res.writableEnded) disconnected(); };
  req.once('aborted', disconnected);
  res.once('close', closed);
  if (req.aborted || res.destroyed) disconnected();
  try {
    const stored = await withSignal(deadline.signal, () => User.findById(req.user._id).select('farm').lean());
    const result = await runAgent({
      messages: recentHistory(req.body.messages),
      lang: req.body.lang || 'en',
      scan: scan ? { label: scan.label, status: scan.status, confidence: scan.confidence, severity: scan.severity ?? null } : null,
      toolbox: createToolbox({ _id: req.user._id, farm: stored?.farm }),
      chat: llm.chat,
      signal: deadline.signal,
    });
    if (!result.reply) return sendError(res, 502, 'AgriBot could not form an answer. Please try again.');
    return res.json({ success: true, data: result });
  } catch (error) {
    if (deadline.signal.aborted) {
      if (!res.destroyed && !res.headersSent && deadline.signal.reason?.code === 'deadline') {
        return sendError(res, 504, deadline.signal.reason.message);
      }
      return;
    }
    if (error instanceof llm.LlmError) {
      console.error('Assistant AI error:', error.message);
      if (error.status === 429) return sendError(res, 429, 'The free AI limit was reached. Please try again in a minute.');
      if (error.message.startsWith('The assistant is not configured')) return sendError(res, 503, error.message);
      return sendError(res, 503, 'The AI service is unavailable right now. Please try again.');
    }
    console.error('Assistant error:', error.message);
    return sendError(res, 500, 'AgriBot could not answer right now.');
  } finally {
    deadline.dispose();
    req.removeListener('aborted', disconnected);
    res.removeListener('close', closed);
  }
});

module.exports = router;
