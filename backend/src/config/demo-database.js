// Shared guard for demo hosting and the seed CLI. Never include URI values in errors.
function validateDemoDatabase(uri, expected = 'agribot_demo') {
  if (!expected || !/^[A-Za-z0-9_-]+$/.test(expected)) throw new Error('Invalid DEMO_DATABASE_NAME.');
  const match = typeof uri === 'string' && uri.match(/^mongodb(?:\+srv)?:\/\/[^/]+\/([^/?]+)(?:\?|$)/);
  let name;
  try { name = match ? decodeURIComponent(match[1]) : null; } catch { name = null; }
  if (name !== expected) throw new Error(`MONGODB_URI must explicitly select the dedicated demo database ${expected}.`);
  return expected;
}

module.exports = validateDemoDatabase;
