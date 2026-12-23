import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { mkdir, mkdtemp, readFile, writeFile } from 'node:fs/promises';
import { join, resolve } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { startLocal } from '../dev/start.mjs';

const edge = process.env.BROWSER_PATH ||
  join(process.env['ProgramFiles(x86)'] ?? '', 'Microsoft', 'Edge', 'Application', 'msedge.exe');
const scratch = resolve('.phase1-tools');
await mkdir(scratch, { recursive: true });
const profile = await mkdtemp(join(scratch, 'browser-'));
const local = await startLocal({ sitePort: 0, workerPort: 0 });
const browser = spawn(edge, [
  '--headless', '--disable-gpu', '--remote-debugging-address=127.0.0.1', '--remote-debugging-port=0',
  `--user-data-dir=${profile}`, 'about:blank',
], { windowsHide: true, stdio: 'ignore' });

let launchError;
browser.on('error', (error) => { launchError = error; });
let socket;
let sequence = 0;
const pending = new Map();
const onEvent = new Map();
const runtimeErrors = [];

async function until(read, label, timeout = 8000) {
  const deadline = Date.now() + timeout;
  while (Date.now() < deadline) {
    const value = await read();
    if (value) return value;
    await delay(70);
  }
  throw new Error(`Timed out waiting for ${label}.`);
}

function command(method, params = {}) {
  return new Promise((resolveCommand, reject) => {
    const id = ++sequence;
    const timer = setTimeout(() => {
      pending.delete(id);
      reject(new Error(`Browser did not answer ${method}.`));
    }, 8000);
    pending.set(id, (reply) => {
      clearTimeout(timer);
      if (reply.error) reject(new Error(reply.error.message));
      else resolveCommand(reply.result);
    });
    socket.send(JSON.stringify({ id, method, params }));
  });
}

async function evaluate(expression) {
  const reply = await command('Runtime.evaluate', { expression, returnByValue: true });
  if (reply.exceptionDetails) throw new Error(`Browser evaluation failed: ${reply.exceptionDetails.text}`);
  return reply.result.value;
}

try {
  const port = await until(async () => {
    if (launchError) throw launchError;
    if (browser.exitCode !== null) throw new Error(`Browser exited with code ${browser.exitCode}.`);
    try {
      return (await readFile(join(profile, 'DevToolsActivePort'), 'utf8')).split(/\r?\n/)[0];
    } catch (error) {
      if (error.code !== 'ENOENT') throw error;
    }
  }, 'the browser DevTools port', 35000);
  const tabs = await (await fetch(`http://127.0.0.1:${port}/json/list`, { signal: AbortSignal.timeout(8000) })).json();
  socket = new WebSocket(tabs.find(({ type }) => type === 'page').webSocketDebuggerUrl);
  await new Promise((resolveSocket, reject) => {
    socket.addEventListener('open', resolveSocket, { once: true });
    socket.addEventListener('error', reject, { once: true });
  });
  socket.addEventListener('message', ({ data }) => {
    const message = JSON.parse(data);
    if (message.id) {
      pending.get(message.id)?.(message);
      pending.delete(message.id);
    } else {
      onEvent.get(message.method)?.(message.params);
    }
  });
  onEvent.set('Runtime.exceptionThrown', ({ exceptionDetails }) => runtimeErrors.push(exceptionDetails.text));
  await command('Runtime.enable');
  await command('Page.enable');
  await command('Emulation.setDeviceMetricsOverride', { width: 1440, height: 1000, deviceScaleFactor: 1, mobile: false });
  await command('Page.navigate', { url: local.siteOrigin });
  const status = (state) => until(() => evaluate(`document.querySelector('#status')?.textContent.startsWith('${state}') && !document.querySelector('#launch').disabled`), state);
  await status('Ready');
  assert.equal(await evaluate('document.documentElement.scrollWidth === innerWidth'), true);
  assert.equal(await evaluate('document.querySelector("#mission-select").labels[0].textContent'), 'Mission');
  for (const type of ['keyDown', 'keyUp']) {
    await command('Input.dispatchKeyEvent', { type, key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9 });
  }
  assert.equal(await evaluate('document.activeElement.textContent'), 'Skip to dashboard');
  await evaluate('document.querySelector(".hero-link").click()');
  assert.equal(await evaluate('location.hash'), '#specialists');
  await evaluate('document.querySelector("[data-agent=nova]").click(); document.querySelector("#launch").focus()');
  for (const type of ['keyDown', 'keyUp']) {
    await command('Input.dispatchKeyEvent', { type, key: 'Enter', code: 'Enter', windowsVirtualKeyCode: 13 });
  }
  await status('Completed');
  assert.equal(await evaluate('document.querySelector("#result h3").textContent'), 'Concept Sprint');
  assert.equal(await evaluate('document.querySelector("#completed").textContent'), '1');
  await evaluate('document.querySelector("#raw summary").click()');
  assert.equal(await evaluate('JSON.parse(document.querySelector("#json").textContent).agent.id'), 'nova');
  assert.equal(await evaluate('document.querySelector("#raw").open'), true);
  console.log('Desktop: real Worker launch, keyboard activation, result, JSON, and no page overflow.');
  if (process.env.BROWSER_ARTIFACTS) {
    const desktop = await command('Page.captureScreenshot', { format: 'png' });
    await writeFile(join(scratch, 'desktop.png'), Buffer.from(desktop.data, 'base64'));
  }

  for (const width of [320, 360, 390, 414]) {
    await command('Emulation.setDeviceMetricsOverride', { width, height: 844, deviceScaleFactor: 1, mobile: true });
    await until(() => evaluate(`innerWidth === ${width}`), 'the mobile viewport');
    assert.equal(await evaluate('document.documentElement.scrollWidth === innerWidth'), true);
    assert.equal(await evaluate('getComputedStyle(document.querySelector(".workspace")).gridTemplateColumns.split(" ").length'), 1);
    assert.equal(await evaluate('document.querySelector(".hero-link").getBoundingClientRect().height >= 44'), true);
  }
  await command('Emulation.setEmulatedMedia', { features: [{ name: 'prefers-reduced-motion', value: 'reduce' }] });
  assert.equal(await evaluate('matchMedia("(prefers-reduced-motion: reduce)").matches'), true);
  await evaluate('document.querySelector("#reset").click(); scrollTo(0,0)');
  assert.equal(await evaluate('document.querySelector("#completed").textContent'), '0');
  assert.equal(await evaluate('document.querySelector("#raw").hidden'), true);
  if (process.env.BROWSER_ARTIFACTS) {
    const mobile = await command('Page.captureScreenshot', { format: 'png' });
    await writeFile(join(scratch, 'mobile.png'), Buffer.from(mobile.data, 'base64'));
  }
  console.log('Mobile emulation at 320, 360, 390, and 414 px: one-column workspace, no page overflow, and reachable launch link. Reduced motion and reset verified.');

  // Simulate a dropped POST at the browser network boundary.
  onEvent.set('Fetch.requestPaused', ({ requestId }) => {
    void command('Fetch.failRequest', { requestId, errorReason: 'Failed' }).catch((error) => runtimeErrors.push(error.message));
  });
  await command('Fetch.enable', { patterns: [{ urlPattern: '*/api/missions' }] });
  await evaluate('document.querySelector("#launch").click()');
  await status('Failed');
  assert.equal(await evaluate('document.querySelector("#failed").textContent'), '1');
  assert.equal(await evaluate('document.querySelector("#completed").textContent'), '0');
  assert.deepEqual(runtimeErrors, []);
  console.log('Browser network error: Failed shown and successful count stayed at zero.');
} finally {
  socket?.close();
  browser.kill();
  await local.close();
}
