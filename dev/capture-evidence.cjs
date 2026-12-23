const assert = require('node:assert/strict');
const fs = require('node:fs/promises');
const path = require('node:path');
const { setTimeout: delay } = require('node:timers/promises');

const root = path.resolve(__dirname, '..');
const screens = path.join(root, 'screens');
const pages = 'https://liat-ai-mission-control.pages.dev';
const worker = 'https://liat-mission-api.liatkaf2003.workers.dev';
const [mode, browserName, tunnelUrl] = process.argv.slice(2);

async function capture(page, filename, method, details) {
  const destination = path.join(screens, filename);
  const log = path.join(screens, 'capture-log.md');
  if ((await fs.lstat(log).catch((error) => {
    if (error.code !== 'ENOENT') throw error;
  }))?.isSymbolicLink()) throw new Error('Capture log is a filesystem link.');
  try {
    await fs.writeFile(destination, await page.screenshot({ animations: 'disabled' }), { flag: 'wx' });
  } catch (error) {
    if (error.code !== 'EEXIST') throw error;
    console.log(`Preserved existing ${filename}. This run did not capture that file.`);
    return;
  }
  await fs.appendFile(log, `\n- ${new Date().toISOString()} · \`${filename}\` · ${method} · ${details}\n`);
  console.log(`Captured ${filename}`);
}

async function go(page, url) {
  return page.goto(url, { waitUntil: 'domcontentloaded', timeout: 15000 });
}

async function production(browser) {
  const desktop = await browser.newContext({ viewport: { width: 1440, height: 1000 } });
  try {
    const apiPage = await desktop.newPage();
    const response = await go(apiPage, worker + '/');
    assert.equal(response.status(), 200);
    assert.equal(new URL(response.url()).origin, worker);
    assert.match(response.headers()['content-type'], /^application\/json/i);
    const catalog = await response.json();
    assert.equal(catalog.mode, 'educational-simulation');
    assert.deepEqual(catalog.agents.map((agent) => agent.id), ['atlas', 'nova', 'orion']);
    assert.ok(catalog.requestId);
    await capture(apiPage, '02-worker-json.png', 'Automated desktop browser', `${worker}/ returned HTTP 200 JSON`);

    const page = await desktop.newPage();
    const siteReply = await go(page, pages + '/');
    assert.equal(siteReply.status(), 200);
    assert.equal(new URL(siteReply.url()).origin, pages);
    await page.getByRole('link', { name: /Launch Mission Control/ }).click();
    assert.equal(new URL(page.url()).hash, '#specialists');
    await page.locator('[data-agent="nova"]').click();
    await page.locator('#mission-select').selectOption('concept-sprint');
    const [mission] = await Promise.all([
      page.waitForResponse((reply) => reply.url() === worker + '/api/missions' && reply.request().method() === 'POST'),
      page.getByRole('button', { name: 'Launch mission' }).click(),
    ]);
    assert.equal(mission.status(), 200);
    assert.deepEqual(mission.request().postDataJSON(), { agentId: 'nova', missionId: 'concept-sprint' });
    const payload = await mission.json();
    assert.equal(payload.mission.id, 'concept-sprint');
    assert.ok(payload.result?.summary && payload.requestId);
    await page.getByText('Completed · Concept Sprint', { exact: true }).waitFor();
    await page.locator('#result').getByText(payload.result.summary, { exact: true }).waitFor();
    await page.locator('#raw summary').click();
    assert.equal(JSON.parse(await page.locator('#json').textContent()).requestId, payload.requestId);
    await page.locator('#mission').scrollIntoViewIfNeeded();
    await capture(page, '03-mission-response.png', 'Automated desktop browser',
      `${pages}/ showed the response to POST ${worker}/api/missions (HTTP 200), including the matching request ID`);
  } finally {
    await desktop.close();
  }

  const mobile = await browser.newContext({
    viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true, deviceScaleFactor: 1,
  });
  try {
    const page = await mobile.newPage();
    assert.equal((await go(page, pages + '/')).status(), 200);
    for (const width of [320, 360, 390, 414]) {
      await page.setViewportSize({ width, height: 844 });
      await page.waitForFunction((expected) => innerWidth === expected, width);
      assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
      const columns = await page.locator('.workspace').first().evaluate((element) => getComputedStyle(element).gridTemplateColumns);
      assert.equal(columns.split(' ').length, 1);
      assert.ok((await page.getByRole('link', { name: /Launch Mission Control/ }).boundingBox()).height >= 44);
    }
    await page.setViewportSize({ width: 390, height: 844 });
    await capture(page, '01-pages-mobile-emulated.png', 'Desktop browser mobile emulation at 390 × 844',
      `${pages}/, with layout checks passed at 320, 360, 390 and 414 CSS px. No physical phone or cellular connection was used`);
  } finally {
    await mobile.close();
  }
}

async function tunnel(browser) {
  assert.match(tunnelUrl ?? '', /^https:\/\/[a-z0-9-]+\.trycloudflare\.com\/hello\.html$/);
  const context = await browser.newContext({ viewport: { width: 1280, height: 800 } });
  try {
    const page = await context.newPage();
    const original = await fs.readFile(path.join(root, 'local/hello.html'));
    for (let attempt = 0; attempt < 12; attempt++) {
      const response = await go(page, tunnelUrl).catch(() => null);
      if (response?.url() === tunnelUrl) {
        const body = await response.body().catch(() => Buffer.alloc(0));
        if (mode === 'tunnel-open' && response.status() === 200 && body.equals(original)) {
          await page.waitForFunction(() => /\d\d:\d\d:\d\d UTC/.test(document.querySelector('#clock')?.textContent ?? ''));
          await capture(page, '04-tunnel-open-browser.png', 'Automated desktop browser',
            `${tunnelUrl} returned HTTP 200 and the exact local page`);
          return;
        }
        if (mode === 'tunnel-closed' && ([404, 410].includes(response.status()) ||
          (response.status() === 530 && /\b1033\b|Cloudflare Tunnel error/i.test(body.toString())))) {
          await capture(page, '05-tunnel-closed-browser.png', 'Automated desktop browser',
            `Fresh browser context loaded the same URL ${tunnelUrl} and received HTTP ${response.status()}`);
          return;
        }
      }
      if (attempt < 11) await delay(2000);
    }
    throw new Error('Tunnel browser check was inconclusive. No screenshot was saved for this check.');
  } finally {
    await context.close();
  }
}

async function main() {
  assert.ok(['production', 'tunnel-open', 'tunnel-closed'].includes(mode));
  assert.ok(['msedge', 'chrome'].includes(browserName));
  const { chromium } = require('../.phase1-tools/evidence-browser/node_modules/playwright');
  const browser = await chromium.launch({ channel: browserName, headless: true, chromiumSandbox: true });
  try {
    if (mode === 'production') {
      const { verifyWorker } = await import('../tests/production.mjs');
      await verifyWorker(worker, pages);
      await production(browser);
    } else {
      await tunnel(browser);
    }
  } finally {
    await browser.close();
  }
}

main().catch((error) => {
  console.error(error.message.split(/\r?\n/)[0]);
  process.exitCode = 1;
});
