import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { startLocal } from '../dev/start.mjs';

let local;
before(async () => { local = await startLocal({ sitePort: 0, workerPort: 0 }); });
after(async () => { await local?.close(); });

const api = (path, init) => fetch(local.workerOrigin + path, init);
const mission = (body) => api('/api/missions', {
  method: 'POST',
  headers: { 'Content-Type': 'application/json', Origin: local.siteOrigin },
  body: JSON.stringify(body),
});

test('public GET exposes the catalog and valid JSON metadata', async () => {
  for (const path of ['/', '/api/status']) {
    const response = await api(path);
    assert.equal(response.status, 200);
    assert.match(response.headers.get('content-type'), /^application\/json/);
    const payload = await response.json();
    assert.equal(payload.mode, 'educational-simulation');
    assert.deepEqual(payload.agents.map(({ id }) => id), ['atlas', 'nova', 'orion']);
    assert.match(payload.requestId, /^[a-f0-9-]{36}$/);
    assert.equal(new Date(payload.timestamp).toISOString(), payload.timestamp);
  }
});

const missions = {
  atlas: ['portfolio-review', 'margin-scan'],
  nova: ['concept-sprint', 'experiment-design'],
  orion: ['delivery-plan', 'risk-review'],
};
const summaries = new Set();
const ids = new Set();
for (const [agentId, missionIds] of Object.entries(missions)) {
  for (const missionId of missionIds) {
    test(`POST ${agentId}/${missionId} returns its own structured result and request ID`, async () => {
      const response = await mission({ agentId, missionId });
      assert.equal(response.status, 200);
      assert.equal(response.headers.get('access-control-allow-origin'), '*');
      const payload = await response.json();
      assert.equal(payload.agent.id, agentId);
      assert.equal(payload.mission.id, missionId);
      assert.match(payload.requestId, /^[a-f0-9-]{36}$/);
      assert.equal(new Date(payload.timestamp).toISOString(), payload.timestamp);
      assert.ok(payload.result.metrics.length >= 2);
      assert.ok(payload.result.findings.length >= 2);
      assert.ok(payload.result.nextStep);
      assert.ok(!summaries.has(payload.result.summary));
      assert.ok(!ids.has(payload.requestId));
      summaries.add(payload.result.summary);
      ids.add(payload.requestId);
    });
  }
}

for (const [label, body, status, code] of [
  ['unknown agent', { agentId: 'invalid', missionId: 'portfolio-review' }, 422, 'UNKNOWN_AGENT'],
  ['unknown mission', { agentId: 'nova', missionId: 'invalid' }, 422, 'UNKNOWN_MISSION'],
  ['cross-agent mission', { agentId: 'atlas', missionId: 'risk-review' }, 422, 'UNKNOWN_MISSION'],
  ['missing agent', { missionId: 'risk-review' }, 400, 'MISSING_PARAMETERS'],
  ['missing mission', { agentId: 'orion' }, 400, 'MISSING_PARAMETERS'],
  ['invalid parameter type', { agentId: ['atlas'], missionId: 'portfolio-review' }, 400, 'MISSING_PARAMETERS'],
  ['null input', null, 400, 'MISSING_PARAMETERS'],
]) {
  test(`${label} returns structured JSON and CORS`, async () => {
    const response = await mission(body);
    assert.equal(response.status, status);
    assert.equal(response.headers.get('access-control-allow-origin'), '*');
    const payload = await response.json();
    assert.equal(payload.error.code, code);
    assert.ok(payload.error.message);
    assert.ok(payload.requestId);
  });
}

test('malformed JSON and unsupported request content type', async () => {
  const invalid = await api('/api/missions', {
    method: 'POST', headers: { 'Content-Type': 'application/json' }, body: '{',
  });
  assert.equal(invalid.status, 400);
  assert.equal((await invalid.json()).error.code, 'INVALID_JSON');
  const unsupported = await api('/api/missions', { method: 'POST', body: '{}' });
  assert.equal(unsupported.status, 415);
  assert.equal((await unsupported.json()).error.code, 'UNSUPPORTED_MEDIA_TYPE');
});

test('wrong method and unknown path expose appropriate HTTP codes', async () => {
  const wrongMethod = await api('/api/missions');
  assert.equal(wrongMethod.status, 405);
  assert.equal(wrongMethod.headers.get('allow'), 'POST, OPTIONS');
  assert.equal((await wrongMethod.json()).error.code, 'METHOD_NOT_ALLOWED');
  const notFound = await api('/missing');
  assert.equal(notFound.status, 404);
  assert.equal((await notFound.json()).error.code, 'NOT_FOUND');
});

test('browser preflight permits POST and JSON', async () => {
  const response = await api('/api/missions', {
    method: 'OPTIONS',
    headers: { Origin: local.siteOrigin, 'Access-Control-Request-Method': 'POST', 'Access-Control-Request-Headers': 'content-type' },
  });
  assert.equal(response.status, 204);
  assert.equal(response.headers.get('access-control-allow-origin'), '*');
  assert.match(response.headers.get('access-control-allow-methods'), /POST/);
  assert.match(response.headers.get('access-control-allow-headers'), /Content-Type/i);
  assert.equal(await response.text(), '');
});

test('local dashboard serves modules and points to the separate Worker origin', async () => {
  const html = await (await fetch(local.siteOrigin)).text();
  assert.match(html, /<script type="module" src="app.js"><\/script>/);
  assert.match(html, /href="#specialists">Launch Mission Control/);
  assert.match(html, /id="specialists" tabindex="-1"/);
  for (const asset of ['/style.css', '/app.js', '/config.js']) {
    const response = await fetch(local.siteOrigin + asset);
    assert.equal(response.status, 200);
    if (asset === '/config.js') assert.ok((await response.text()).includes(local.workerOrigin));
  }
  assert.notEqual(local.siteOrigin, local.workerOrigin);
  assert.equal((await fetch(local.siteOrigin + '/PRD.md')).status, 404);
});
