import { createServer } from 'node:http';
import { readFile } from 'node:fs/promises';
import { pathToFileURL } from 'node:url';
import worker from '../worker/worker.js';

const host = '127.0.0.1';
const siteFiles = new Map([
  ['/', ['index.html', 'text/html']],
  ['/index.html', ['index.html', 'text/html']],
  ['/style.css', ['style.css', 'text/css']],
  ['/app.js', ['app.js', 'text/javascript']],
  ['/config.js', ['config.js', 'text/javascript']],
]);

function listen(server, port) {
  return new Promise((resolve, reject) => {
    server.once('error', reject);
    server.listen(port, host, () => {
      server.off('error', reject);
      resolve(server);
    });
  });
}

export async function startLocal({ sitePort = 4173, workerPort = 8787 } = {}) {
  const api = await listen(createServer(async (request, response) => {
    try {
      const origin = `http://${host}:${api.address().port}`;
      const options = { method: request.method, headers: request.headers };
      if (request.method !== 'GET' && request.method !== 'HEAD') {
        options.body = request;
        options.duplex = 'half';
      }
      const reply = await worker.fetch(new Request(new URL(request.url, origin), options));
      response.writeHead(reply.status, Object.fromEntries(reply.headers));
      response.end(request.method === 'HEAD' ? undefined : Buffer.from(await reply.arrayBuffer()));
      // Drain request bodies the Worker rejected before reading.
      request.resume();
    } catch {
      if (!response.headersSent) response.writeHead(500);
      response.end();
    }
  }), workerPort);
  const workerOrigin = `http://${host}:${api.address().port}`;

  let site;
  try {
    site = await listen(createServer(async (request, response) => {
      const pathname = new URL(request.url, `http://${host}`).pathname;
      const file = siteFiles.get(pathname);
      if (!file) {
        response.writeHead(404).end();
        return;
      }
      try {
        let body = await readFile(new URL(`../site/${file[0]}`, import.meta.url), 'utf8');
        if (file[0] === 'config.js') body = body.replace('http://127.0.0.1:8787', workerOrigin);
        response.writeHead(200, { 'Content-Type': `${file[1]}; charset=utf-8`, 'Cache-Control': 'no-store' });
        response.end(body);
      } catch {
        response.writeHead(500).end();
      }
    }), sitePort);
  } catch (error) {
    api.close();
    throw error;
  }
  return {
    workerOrigin,
    siteOrigin: `http://${host}:${site.address().port}`,
    close: () => Promise.all([site, api].map((server) => new Promise((resolve) => server.close(resolve)))),
  };
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const local = await startLocal();
  console.log(`Dashboard  ${local.siteOrigin}`);
  console.log(`Worker     ${local.workerOrigin}/`);
  console.log('Local Node.js harness running the Worker module. Press Ctrl+C to stop.');
}
