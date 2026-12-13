const ASSISTANT_DEADLINE_MS = 50 * 1000;

class AssistantAbortError extends Error {
  constructor(code = 'deadline') {
    super(code === 'deadline' ? 'AgriBot took too long to answer. Please try again.' : 'The assistant request was cancelled.');
    this.name = 'AssistantAbortError';
    this.code = code;
    this.status = code === 'deadline' ? 504 : 499;
  }
}

function throwIfAborted(signal) {
  if (signal?.aborted) throw signal.reason ?? new AssistantAbortError('cancelled');
}

// A cancellable timer and optional parent signal. Dispose on normal completion too.
function createDeadline({ timeoutMs = ASSISTANT_DEADLINE_MS, signal, reason = new AssistantAbortError() } = {}) {
  const controller = new AbortController();
  let timer;
  const parentAbort = () => controller.abort(signal.reason ?? new AssistantAbortError('cancelled'));
  const dispose = () => {
    clearTimeout(timer);
    signal?.removeEventListener('abort', parentAbort);
    controller.signal.removeEventListener('abort', dispose);
  };
  controller.signal.addEventListener('abort', dispose, { once: true });
  if (signal?.aborted) parentAbort();
  else {
    signal?.addEventListener('abort', parentAbort, { once: true });
    timer = setTimeout(() => controller.abort(reason), timeoutMs);
  }
  return { signal: controller.signal, abort: (error) => controller.abort(error), dispose };
}

// Also bounds work (such as database queries) which cannot consume an AbortSignal.
// Both resolution handlers stay attached, so a late rejection is always observed.
function withSignal(signal, operation) {
  if (!signal) return Promise.resolve().then(operation);
  return new Promise((resolve, reject) => {
    const cleanup = () => signal.removeEventListener('abort', aborted);
    const aborted = () => {
      cleanup();
      reject(signal.reason ?? new AssistantAbortError('cancelled'));
    };
    if (signal.aborted) return aborted();
    signal.addEventListener('abort', aborted, { once: true });
    let pending;
    try {
      pending = operation();
    } catch (error) {
      cleanup();
      reject(error);
      return;
    }
    Promise.resolve(pending).then((value) => {
      cleanup();
      if (signal.aborted) aborted();
      else resolve(value);
    }, (error) => {
      cleanup();
      reject(error);
    });
  });
}

module.exports = { ASSISTANT_DEADLINE_MS, AssistantAbortError, createDeadline, throwIfAborted, withSignal };
