// Build first: flutter build web -t lib/main_screenshots.dart --no-wasm-dry-run
// Serve build/web on localhost:8765, then run with Playwright installed.
// PLAYWRIGHT_MODULE can point to an existing Playwright index.mjs.
// CHROMIUM_EXECUTABLE can select an existing Chromium executable.
import { mkdir, writeFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';

const { chromium } = await import(process.env.PLAYWRIGHT_MODULE || 'playwright');
const output = fileURLToPath(new URL('../../docs/screenshots/', import.meta.url));
await mkdir(output, { recursive: true });
const browser = await chromium.launch({
  headless: true,
  ...(process.env.CHROMIUM_EXECUTABLE ? { executablePath: process.env.CHROMIUM_EXECUTABLE } : {}),
  args: ['--enable-unsafe-swiftshader'],
});
const context = await browser.newContext({
  viewport: { width: 430, height: 932 }, deviceScaleFactor: 3,
  isMobile: true, hasTouch: true, locale: 'en-IN', timezoneId: 'Asia/Kolkata',
});
const report = [];
try {
  for (const [index, screen] of ['dashboard', 'disease', 'assistant', 'map'].entries()) {
    const page = await context.newPage();
    const errors = [];
    let imageryTiles = 0;
    page.on('pageerror', error => errors.push(error.message));
    page.on('response', response => {
      if (response.url().includes('World_Imagery/MapServer/tile/') && response.ok()) imageryTiles++;
    });
    await page.addInitScript(() => {
      const OriginalDate = Date;
      const fixed = OriginalDate.parse('2026-12-10T04:11:00+00:00');
      globalThis.Date = class extends OriginalDate {
        constructor(...args) { super(...(args.length ? args : [fixed])); }
        static now() { return fixed; }
      };
    });
    await page.goto(`${process.env.APP_URL || 'http://127.0.0.1:8765'}/?screen=${screen}`, { waitUntil: 'load' });
    await page.locator('flt-glass-pane').waitFor({ state: 'attached', timeout: 60000 });
    await page.waitForTimeout(screen === 'map' ? 15000 : 10000);
    const file = `${String(index + 1).padStart(2, '0')}-${screen === 'disease' ? 'disease-detection' : screen === 'assistant' ? 'multilingual-assistant' : screen === 'map' ? 'satellite-map' : screen}.png`;
    await page.screenshot({ path: `${output}${file}`, animations: 'disabled' });
    report.push({ screen, file, errors, imageryTiles });
    console.log(JSON.stringify(report.at(-1)));
    await page.close();
  }
  await writeFile(`${output}capture-report.json`, JSON.stringify(report, null, 2));
  if (report.some(item => item.errors.length)) process.exitCode = 1;
  if (!report.find(item => item.screen === 'map').imageryTiles) process.exitCode = 1;
} finally {
  await browser.close();
}
