import { workerOrigin } from './config.js';

const byId = (id) => document.getElementById(id);
const select = byId('mission-select');
const result = byId('result');
const launch = byId('launch');
const retry = byId('retry');
const agentButtons = [...document.querySelectorAll('[data-agent]')];
const flowButtons = [...document.querySelectorAll('[data-flow]')];
const flowText = {
  browser: 'The browser sends the selected agent and mission as an HTTP request.',
  worker: 'The Worker validates the request and runs the selected simulation using server-side data.',
  json: 'The browser reads the JSON response and updates the output and session statistics.',
};

let agentId = 'atlas';
let catalog = [];
let activeRequest = null;
let completed = 0;
let failed = 0;
let completedTime = 0;

function element(tag, text, className) {
  const node = document.createElement(tag);
  if (text) node.textContent = text;
  if (className) node.className = className;
  return node;
}

function setStatus(state, message) {
  const status = byId('status');
  status.className = `status ${state.toLowerCase()}`;
  status.textContent = `${state} · ${message}`;
  result.setAttribute('aria-busy', String(state === 'Processing'));
}

function setFlow(active = '') {
  for (const button of flowButtons) button.dataset.active = String(button.dataset.flow === active);
}

function showEmpty(message = 'Awaiting mission data') {
  const icon = element('span', '⌘');
  icon.setAttribute('aria-hidden', 'true');
  const placeholder = element('div', '', 'empty');
  placeholder.append(icon, element('p', message));
  result.replaceChildren(placeholder);
}

function showJson(payload) {
  const raw = byId('raw');
  raw.open = false;
  raw.hidden = !payload;
  byId('json').textContent = payload ? JSON.stringify(payload, null, 2) : '';
}

function showResult(payload) {
  const metrics = element('dl', '', 'result-metrics');
  for (const { label, value } of payload.result.metrics) {
    const item = element('div');
    item.append(element('dt', label), element('dd', value));
    metrics.append(item);
  }
  const findings = element('ul', '', 'findings');
  for (const { title, detail } of payload.result.findings) {
    const item = element('li');
    item.append(element('strong', `${title} · `), document.createTextNode(detail));
    findings.append(item);
  }
  const next = element('p', '', 'next-step');
  next.append(element('strong', 'Next step · '), document.createTextNode(payload.result.nextStep));
  result.replaceChildren(element('h3', payload.mission.title, 'result-title'),
    element('p', payload.result.summary, 'result-summary'), metrics, findings, next);
  showJson(payload);
}

function renderStats() {
  byId('completed').textContent = completed;
  byId('failed').textContent = failed;
  byId('latency').textContent = completed ? `${Math.round(completedTime / completed)} ms` : '—';
}

function log(text) {
  const list = byId('log');
  const timestamp = new Date().toLocaleTimeString([], { hour: '2-digit', minute: '2-digit', second: '2-digit' });
  list.prepend(element('li', `${timestamp} · ${text}`));
  if (list.children.length > 30) list.lastElementChild.remove();
  byId('empty-log').hidden = true;
}

function selectedAgent() {
  return catalog.find((agent) => agent.id === agentId);
}

function renderBrief() {
  const mission = selectedAgent()?.missions.find((entry) => entry.id === select.value);
  byId('mission-brief').textContent = mission?.brief ?? '';
  launch.disabled = !mission || !!activeRequest;
}

function renderMissions(placeholder = 'Catalog unavailable') {
  const missions = selectedAgent()?.missions ?? [];
  select.replaceChildren(...(missions.length
    ? missions.map(({ id, title }) => new Option(title, id))
    : [new Option(placeholder, '')]));
  select.disabled = !missions.length || !!activeRequest;
  for (const button of agentButtons) {
    button.setAttribute('aria-pressed', String(button.dataset.agent === agentId));
  }
  renderBrief();
}

async function readJson(path, options = {}) {
  if (!workerOrigin) throw new Error('The Worker URL is not configured.');
  const timeout = AbortSignal.timeout(10000);
  const signal = options.signal ? AbortSignal.any([options.signal, timeout]) : timeout;
  let response;
  try {
    response = await fetch(new URL(path, workerOrigin), { ...options, signal });
  } catch {
    throw new Error(timeout.aborted ? 'The Worker did not respond in time.' : 'Could not reach the Worker.');
  }
  let payload;
  try {
    payload = await response.json();
  } catch {
    throw new Error(`The Worker did not return readable JSON (HTTP ${response.status}).`);
  }
  if (!response.ok) {
    const message = typeof payload?.error?.message === 'string' ? payload.error.message : 'The Worker rejected the request.';
    throw Object.assign(new Error(`HTTP ${response.status} · ${message}`), { payload });
  }
  return payload;
}

function isCatalog(payload) {
  return Array.isArray(payload?.agents) && agentButtons.every(({ dataset }) =>
    payload.agents.some((agent) => agent?.id === dataset.agent &&
      Array.isArray(agent.missions) && agent.missions.length &&
      agent.missions.every((mission) => typeof mission?.id === 'string' &&
        typeof mission.title === 'string' && typeof mission.brief === 'string')));
}

async function loadCatalog() {
  retry.hidden = true;
  renderMissions('Loading mission catalog…');
  setStatus('Ready', 'Connecting to the Worker');
  try {
    const payload = await readJson('/api/status');
    if (!isCatalog(payload)) throw new Error('The Worker returned an invalid mission catalog.');
    catalog = payload.agents;
    renderMissions();
    setStatus('Ready', 'Choose a mission to launch');
  } catch (error) {
    renderMissions();
    setStatus('Failed', error.message);
    retry.hidden = false;
  }
}

function validResult(payload, missionId, requestedAgent) {
  const data = payload?.result;
  return payload?.mode === 'educational-simulation' && typeof payload.requestId === 'string' &&
    Number.isFinite(Date.parse(payload.timestamp)) && payload.agent?.id === requestedAgent &&
    payload.mission?.id === missionId && typeof payload.mission.title === 'string' &&
    typeof data?.summary === 'string' && typeof data.nextStep === 'string' &&
    Array.isArray(data.metrics) && data.metrics.every((item) => typeof item?.label === 'string' && typeof item.value === 'string') &&
    Array.isArray(data.findings) && data.findings.every((item) => typeof item?.title === 'string' && typeof item.detail === 'string');
}

byId('mission-form').addEventListener('submit', async (event) => {
  event.preventDefault();
  if (activeRequest) return;
  const mission = selectedAgent()?.missions.find((entry) => entry.id === select.value);
  if (!mission) return;
  const requestedAgent = agentId;
  const controller = new AbortController();
  activeRequest = controller;
  const started = performance.now();
  select.disabled = true;
  launch.disabled = true;
  for (const button of agentButtons) button.disabled = true;
  showJson(null);
  showEmpty('Waiting for the Worker…');
  setStatus('Processing', mission.title);
  setFlow('worker');
  log(`Sent ${mission.title}`);
  try {
    const payload = await readJson('/api/missions', {
      method: 'POST', headers: { 'Content-Type': 'application/json' }, signal: controller.signal,
      body: JSON.stringify({ agentId: requestedAgent, missionId: mission.id }),
    });
    if (activeRequest !== controller) return;
    if (!validResult(payload, mission.id, requestedAgent)) throw new Error('The Worker returned an invalid mission result.');
    showResult(payload);
    completed++;
    completedTime += performance.now() - started;
    setStatus('Completed', mission.title);
    setFlow('json');
    log(`Completed ${mission.title}`);
  } catch (error) {
    if (activeRequest !== controller) return;
    failed++;
    showEmpty('Mission failed');
    showJson(error.payload);
    setStatus('Failed', error.message);
    setFlow();
    log(`Failed ${mission.title}`);
  } finally {
    if (activeRequest === controller) {
      activeRequest = null;
      for (const button of agentButtons) button.disabled = false;
      select.disabled = false;
      renderBrief();
      renderStats();
    }
  }
});

for (const button of agentButtons) {
  button.addEventListener('click', () => {
    if (agentId === button.dataset.agent) return;
    agentId = button.dataset.agent;
    renderMissions(catalog.length ? 'Catalog unavailable' : select.options[0]?.textContent);
  });
}
for (const button of flowButtons) {
  button.addEventListener('click', () => {
    for (const item of flowButtons) item.setAttribute('aria-pressed', String(item === button));
    byId('flow-detail').textContent = flowText[button.dataset.flow];
  });
}
select.addEventListener('change', renderBrief);
retry.addEventListener('click', loadCatalog);
byId('reset').addEventListener('click', () => {
  activeRequest?.abort();
  activeRequest = null;
  completed = failed = completedTime = 0;
  for (const button of agentButtons) button.disabled = false;
  byId('log').replaceChildren();
  byId('empty-log').hidden = false;
  showEmpty();
  showJson(null);
  setFlow();
  renderStats();
  if (catalog.length) {
    renderMissions();
    setStatus('Ready', 'Choose a mission to launch');
  }
});

// Original, deterministic canvas illustration. It requires no image or font service.
function drawOrbit() {
  const canvas = byId('orbit');
  const context = canvas.getContext('2d');
  if (!context) return;
  const { width, height } = canvas.getBoundingClientRect();
  const dpr = Math.min(devicePixelRatio || 1, 2);
  canvas.width = Math.round(width * dpr);
  canvas.height = Math.round(height * dpr);
  context.scale(dpr, dpr);
  const mobile = width <= 620;
  const x = width * (mobile ? .63 : .77);
  const y = height * (mobile ? .82 : .51);
  const scale = Math.min(width * (mobile ? .27 : .17), height * (mobile ? .21 : .36));
  let seed = 28;
  const random = () => {
    seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0;
    return seed / 2 ** 32;
  };
  const glow = context.createRadialGradient(x, y, 0, x, y, scale * 1.95);
  glow.addColorStop(0, '#97b8ff55');
  glow.addColorStop(.47, '#667fff30');
  glow.addColorStop(1, '#667fff00');
  context.fillStyle = glow;
  context.fillRect(0, 0, width, height);
  for (let i = 0; i < 240; i++) {
    const sx = random() * width;
    const sy = random() * height;
    const density = mobile ? sy / height : sx / width;
    context.fillStyle = `rgba(192,208,255,${random() * density ** 3 * .82})`;
    context.fillRect(sx, sy, i % 9 ? 1 : 2, i % 9 ? 1 : 2);
  }
  const ring = (radius, squash, angle, color, thickness, dash = []) => {
    context.beginPath();
    context.setLineDash(dash);
    context.ellipse(x, y, radius, radius * squash, angle, 0, Math.PI * 2);
    context.strokeStyle = color;
    context.lineWidth = thickness;
    context.stroke();
  };
  ring(scale * 1.62, .96, -.21, '#a8beff53', 1, [2, 7]);
  ring(scale * 1.45, .94, -.21, '#a8beff42', 1);
  ring(scale * 1.3, .49, -.44, '#91acff90', 1.1);
  ring(scale * 1.49, .38, .47, '#9ca2ff70', 1.2);
  ring(scale * .68, 1, 0, '#b3c4ff89', 1);
  for (let i = 0; i < 1180; i++) {
    const a = i * Math.PI * (3 - Math.sqrt(5));
    const v = 1 - i / 590;
    const r = Math.sqrt(1 - v * v);
    const px = Math.cos(a) * r;
    const depth = Math.sin(a) * r;
    const py = .91 * v + .415 * depth;
    const light = .2 + .5 * ((depth + 1) / 2);
    context.fillStyle = `rgba(173,199,255,${light})`;
    context.fillRect(x + px * scale * .67, y + py * scale * .67, 1.2, 1.2);
  }
  context.setLineDash([]);
  for (const [dx, dy] of [[-1.18, -.55], [1.3, -.24], [.45, .73], [-.6, .44], [.69, -.56]]) {
    context.beginPath();
    context.arc(x + dx * scale, y + dy * scale, 3, 0, Math.PI * 2);
    context.fillStyle = '#d6e6ff';
    context.shadowColor = '#9bbaff';
    context.shadowBlur = 14;
    context.fill();
  }
  context.shadowBlur = 0;
}

new ResizeObserver(drawOrbit).observe(byId('orbit'));
loadCatalog();
