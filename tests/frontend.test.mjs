import assert from 'node:assert/strict';
import { setTimeout as delay } from 'node:timers/promises';
import { after, before, test } from 'node:test';
import { runInNewContext } from 'node:vm';
import { startLocal } from '../dev/start.mjs';

// A minimal DOM fixture for exercising dashboard events with real loopback HTTP.
// Layout, keyboard navigation, and assistive technology require a browser.
class Element {
  constructor(text = '', value = '') {
    this.textContent = text;
    this.value = value;
    this.children = [];
    this.dataset = {};
    this.attributes = {};
    this.listeners = {};
  }

  get options() { return this.children; }
  get lastElementChild() { return this.children.at(-1); }
  addEventListener(name, listener) { this.listeners[name] = listener; }
  setAttribute(name, value) { this.attributes[name] = value; }
  fire(name) { return this.listeners[name]({ preventDefault() {} }); }
  append(...children) { this.children.push(...children); }
  prepend(child) { this.children.unshift(child); }
  replaceChildren(...children) {
    this.children = children;
    this.value = children[0]?.value ?? '';
  }
}

let local;
let source;
before(async () => {
  local = await startLocal({ sitePort: 0, workerPort: 0 });
  const response = await fetch(local.siteOrigin + '/app.js');
  source = (await response.text()).replace(/^import .*;\r?\n/, '');
});
after(async () => { await local?.close(); });

function dashboard(fetcher = () => fetch) {
  const nodes = new Map();
  const byId = (id) => {
    if (!nodes.has(id)) nodes.set(id, new Element());
    return nodes.get(id);
  };
  const group = (key, values) => values.map((value) => {
    const node = new Element();
    node.dataset[key] = value;
    return node;
  });
  const agents = group('agent', ['atlas', 'nova', 'orion']);
  const flow = group('flow', ['browser', 'worker', 'json']);
  const requests = [];
  runInNewContext(source, {
    document: {
      getElementById: byId,
      createElement: () => new Element(),
      createTextNode: (text) => new Element(text),
      querySelectorAll: (selector) => selector === '[data-agent]' ? agents : flow,
    },
    workerOrigin: local.workerOrigin,
    fetch: (url, init) => {
      requests.push({ url, init });
      return fetcher(url, init)(url, init);
    },
    ResizeObserver: class { observe() {} },
    Option: Element,
    performance, URL, AbortController, AbortSignal,
  });
  return { byId, agents, flow, requests };
}

async function waitFor(condition) {
  for (let i = 0; i < 100; i++) {
    if (condition()) return;
    await delay(15);
  }
  throw new Error('Dashboard did not reach the expected state.');
}

const status = (ui) => ui.byId('status').textContent;
const ready = (ui) => waitFor(() => /Choose a mission/.test(status(ui)));
const launch = (ui) => ui.byId('mission-form').fire('submit');

test('dashboard uses real HTTP for catalog and launch, renders output, and resets', async () => {
  let release;
  const gate = new Promise((resolve) => { release = resolve; });
  const ui = dashboard((url) => url.pathname === '/api/missions'
    ? async (...args) => { await gate; return fetch(...args); }
    : fetch);
  await ready(ui);
  ui.agents[1].fire('click');
  assert.equal(ui.agents[1].attributes['aria-pressed'], 'true');
  ui.byId('mission-select').value = 'experiment-design';
  ui.byId('mission-select').fire('change');
  const pending = launch(ui);
  assert.match(status(ui), /^Processing/);
  assert.equal(ui.byId('launch').disabled, true);
  assert.equal(ui.byId('result').attributes['aria-busy'], 'true');
  assert.equal(ui.flow[1].dataset.active, 'true');
  release();
  await pending;
  assert.match(status(ui), /^Completed/);
  assert.equal(ui.byId('result').children[0].textContent, 'Experiment Design');
  const raw = JSON.parse(ui.byId('json').textContent);
  assert.equal(raw.agent.id, 'nova');
  assert.equal(raw.mission.id, 'experiment-design');
  assert.ok(raw.requestId);
  assert.equal(ui.byId('completed').textContent, 1);
  assert.equal(ui.byId('failed').textContent, 0);
  assert.equal(ui.byId('log').children.length, 2);
  assert.equal(ui.flow[2].dataset.active, 'true');
  ui.flow[1].fire('click');
  assert.match(ui.byId('flow-detail').textContent, /validates the request/);
  assert.equal(ui.requests[0].url.pathname, '/api/status');
  assert.equal(ui.requests[1].init.method, 'POST');
  ui.byId('reset').fire('click');
  assert.match(status(ui), /^Ready/);
  assert.equal(ui.byId('log').children.length, 0);
  assert.equal(ui.byId('completed').textContent, 0);
  assert.equal(ui.byId('raw').hidden, true);
});

test('dashboard displays real Worker errors without incrementing completions', async () => {
  const ui = dashboard((url) => url.pathname === '/api/missions'
    ? (endpoint, init) => fetch(endpoint, { ...init, body: JSON.stringify({ agentId: 'atlas', missionId: 'invalid' }) })
    : fetch);
  await ready(ui);
  await launch(ui);
  assert.match(status(ui), /^Failed.*HTTP 422/);
  assert.equal(ui.byId('completed').textContent, 0);
  assert.equal(ui.byId('failed').textContent, 1);
  assert.equal(ui.byId('launch').disabled, false);
  assert.equal(JSON.parse(ui.byId('json').textContent).error.code, 'UNKNOWN_MISSION');
});

test('a successful HTTP status with an invalid result never counts as completed', async () => {
  const ui = dashboard((url) => url.pathname === '/api/missions'
    ? async (...args) => {
      const reply = await fetch(...args);
      return Response.json({ requestId: (await reply.json()).requestId });
    }
    : fetch);
  await ready(ui);
  await launch(ui);
  assert.match(status(ui), /^Failed.*invalid mission result/);
  assert.equal(ui.byId('completed').textContent, 0);
  assert.equal(ui.byId('failed').textContent, 1);
});

test('result and raw JSON render markup-like content as literal text', async () => {
  const markup = '<b>Example response</b>';
  const ui = dashboard((url) => url.pathname === '/api/missions'
    ? async (...args) => {
      const payload = await (await fetch(...args)).json();
      payload.result.summary = markup;
      return Response.json(payload);
    }
    : fetch);
  await ready(ui);
  await launch(ui);
  assert.equal(ui.byId('result').children[1].textContent, markup);
  assert.equal(JSON.parse(ui.byId('json').textContent).result.summary, markup);
});

test('catalog error disables launch and retry requests the real catalog again', async () => {
  let first = true;
  const ui = dashboard((url) => {
    if (!first) return fetch;
    first = false;
    return () => fetch(new URL('/missing', url));
  });
  await waitFor(() => /^Failed/.test(status(ui)));
  assert.equal(ui.byId('retry').hidden, false);
  assert.equal(ui.byId('launch').disabled, true);
  await ui.byId('retry').fire('click');
  await ready(ui);
  assert.equal(ui.byId('retry').hidden, true);
  assert.equal(ui.byId('launch').disabled, false);
});

test('reset during processing prevents a late response from repopulating the session', async () => {
  let release;
  const gate = new Promise((resolve) => { release = resolve; });
  const ui = dashboard((url) => url.pathname === '/api/missions'
    ? async (...args) => { const reply = await fetch(...args); await gate; return reply; }
    : fetch);
  await ready(ui);
  const pending = launch(ui);
  assert.match(status(ui), /^Processing/);
  ui.byId('reset').fire('click');
  release();
  await pending;
  assert.match(status(ui), /^Ready/);
  assert.equal(ui.byId('completed').textContent, 0);
  assert.equal(ui.byId('failed').textContent, 0);
  assert.equal(ui.byId('log').children.length, 0);
});
