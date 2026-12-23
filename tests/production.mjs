import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { pathToFileURL } from 'node:url';
import { setTimeout as delay } from 'node:timers/promises';

const expected = {
  atlas: ['portfolio-review', 'margin-scan'],
  nova: ['concept-sprint', 'experiment-design'],
  orion: ['delivery-plan', 'risk-review'],
};

async function publicGet(url, retry) {
  for (let attempt = 0; ; attempt++) {
    const response = await fetch(url, { redirect: 'manual', signal: AbortSignal.timeout(10000) })
      .catch((error) => {
        if (!retry || attempt === 11) throw error;
      });
    if (response && (!retry || attempt === 11 || ![404, 502, 503, 523].includes(response.status))) return response;
    await response?.body?.cancel();
    await delay(4000);
  }
}

export async function verifyWorker(worker, origin = undefined, retry = false) {
  const status = await publicGet(new URL('/', worker), retry);
  assert.equal(status.status, 200, 'Worker root status');
  assert.match(status.headers.get('content-type'), /^application\/json\b/i);
  const catalog = await status.json();
  assert.equal(catalog.service, "Liat's AI Mission Control");
  assert.equal(catalog.mode, 'educational-simulation');
  assert.deepEqual(Object.fromEntries(catalog.agents.map(({ id, missions }) =>
    [id, missions.map((mission) => mission.id)])), expected);
  const ids = new Set();
  const summaries = new Set();
  const metadata = (payload) => {
    assert.match(payload.requestId, /^[a-f0-9-]{36}$/i);
    assert.ok(!ids.has(payload.requestId));
    ids.add(payload.requestId);
    assert.equal(new Date(payload.timestamp).toISOString(), payload.timestamp);
  };
  metadata(catalog);
  const endpoint = new URL('/api/missions', worker);
  const allowOrigin = (response) => {
    const allowed = response.headers.get('access-control-allow-origin');
    assert.ok(allowed === '*' || allowed === origin, 'Worker must allow the deployed Pages origin');
  };
  const submit = async (body, code = 200) => {
    const headers = { 'Content-Type': 'application/json' };
    if (origin) headers.Origin = origin;
    const response = await fetch(endpoint, {
      method: 'POST', headers, body: JSON.stringify(body), redirect: 'manual', signal: AbortSignal.timeout(10000),
    });
    assert.equal(response.status, code);
    assert.match(response.headers.get('content-type'), /^application\/json\b/i);
    if (origin) allowOrigin(response);
    const payload = await response.json();
    metadata(payload);
    return payload;
  };
  if (origin) {
    const options = await fetch(endpoint, {
      method: 'OPTIONS', redirect: 'manual', signal: AbortSignal.timeout(10000),
      headers: { Origin: origin, 'Access-Control-Request-Method': 'POST', 'Access-Control-Request-Headers': 'content-type' },
    });
    assert.equal(options.status, 204);
    allowOrigin(options);
    assert.match(options.headers.get('access-control-allow-methods'), /\bPOST\b/i);
    assert.match(options.headers.get('access-control-allow-headers'), /\bcontent-type\b/i);
    const crossOriginCatalog = await fetch(new URL('/api/status', worker), {
      headers: { Origin: origin }, redirect: 'manual', signal: AbortSignal.timeout(10000),
    });
    assert.equal(crossOriginCatalog.status, 200);
    allowOrigin(crossOriginCatalog);
    metadata(await crossOriginCatalog.json());
  }
  for (const [agentId, missions] of Object.entries(expected)) {
    for (const missionId of missions) {
      const reply = await submit({ agentId, missionId });
      assert.equal(reply.agent.id, agentId);
      assert.equal(reply.mission.id, missionId);
      assert.ok(reply.result.summary && reply.result.metrics.length && reply.result.findings.length && reply.result.nextStep);
      assert.ok(!summaries.has(reply.result.summary));
      summaries.add(reply.result.summary);
    }
  }
  assert.equal((await submit({}, 400)).error.code, 'MISSING_PARAMETERS');
  assert.equal((await submit({ agentId: 'unknown', missionId: 'risk-review' }, 422)).error.code, 'UNKNOWN_AGENT');
  assert.equal((await submit({ agentId: 'atlas', missionId: 'risk-review' }, 422)).error.code, 'UNKNOWN_MISSION');
}

export async function verifyPages(pages, worker, retry = false) {
  const html = await publicGet(new URL('/', pages), retry);
  assert.equal(html.status, 200, 'Pages root status');
  assert.match(html.headers.get('content-type'), /^text\/html\b/i);
  assert.match(await html.text(), /Launch Mission Control/);
  for (const file of ['config.js', 'app.js', 'style.css']) {
    const asset = await publicGet(new URL('/' + file, pages), retry);
    assert.equal(asset.status, 200, 'Pages asset ' + file);
    const content = await asset.text();
    const localSource = await readFile(new URL('../site/' + file, import.meta.url), 'utf8');
    assert.equal(content, localSource, 'Pages asset must match the prepared upload: ' + file);
    if (file === 'config.js') {
      assert.equal(content.match(/^export const productionWorkerOrigin = '([^']*)';\s*$/m)?.[1], worker);
    }
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const [workerUrl, pagesUrl] = process.argv.slice(2);
  assert.match(workerUrl ?? '', /^https:\/\/[a-z0-9-]+\.[a-z0-9-]+\.workers\.dev$/);
  if (pagesUrl) assert.match(pagesUrl, /^https:\/\/[a-z0-9-]+\.pages\.dev$/);
  if (pagesUrl) await verifyPages(pagesUrl, workerUrl, true);
  await verifyWorker(workerUrl, pagesUrl, true);
  console.log(pagesUrl
    ? 'Verified public Pages HTML/assets, production Worker origin, six missions, three errors, and Pages CORS.'
    : 'Verified public Worker JSON, six missions, three errors, and request metadata.');
}
