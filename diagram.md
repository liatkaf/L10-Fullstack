# Application architecture

```mermaid
flowchart LR
    Browser["Browser dashboard"] <-->|HTML, CSS, and JS| Site["Local Node HTTP server · :4173"]
    Browser -->|GET catalog and POST mission| API["Local Node Worker adapter · :8787"]
    API -->|Fetch Request| Worker["worker/worker.js"]
    Worker -->|Fetch Response| API
    API -->|JSON result or structured error| Browser
    Demo["Browser"] <-->|Standalone HTML| Python["Local Python server · :8000"]
```

The dashboard loads mission names and descriptions from the catalog. It posts the selected IDs to the Worker, which validates the input and generates a request ID, timestamp, and a simulation result or structured error. The browser checks the response and renders text through DOM APIs. Completed statistics count only valid successful responses. A session reset cancels the browser-side request and discards late results.

The frontend and API run on separate loopback origins so the browser uses CORS locally, as it will with separate Cloudflare deployments. The local Node adapter passes Fetch API requests to the same module that will run in Cloudflare Workers.

## Production topology

```mermaid
flowchart LR
    Browser["Visitor's browser"] <-->|Dashboard assets over HTTPS| Pages["Cloudflare Pages · production main"]
    Browser <-->|JSON mission API over HTTPS with CORS| Worker["Separate Cloudflare Worker · workers.dev"]
```

The deployment script verifies the Worker before inserting its canonical HTTPS origin in `site/config.js`. It then uploads the four static files in `site/` with Cloudflare Pages Direct Upload. The deployment and later browser capture verified the production flow. The review retrieved the Worker origin from the published GitHub configuration. [Production deployment record](DEPLOYMENT.md) · [Browser capture log](screens/capture-log.md)

## Quick Tunnel experiment

```mermaid
flowchart LR
    Phone["Phone on cellular"] -->|Temporary HTTPS URL| Edge["Cloudflare Quick Tunnel"]
    Edge -->|While cloudflared runs| Python["Python bound to 127.0.0.1"]
    Terminal["Local HTTP probe"] --> Python
    Python -->|GET /hello.html only| Page["Standalone local page"]
```

The script stops cloudflared first and verifies the local server separately from public reachability. In the recorded run, cloudflared registered over QUIC and Python still returned HTTP 200 after shutdown of the connector. Windows DNS failures left the public probes inconclusive. Liat reported an open cellular page during the run and an unavailable page at the same URL in a later 5G check. [Experiment record and follow-up](TUNNEL.md)
