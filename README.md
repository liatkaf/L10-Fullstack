# Liat's AI Mission Control

- [Open the public dashboard on Cloudflare Pages](https://liat-ai-mission-control.pages.dev/)
- [Open the public Worker JSON and mission catalog](https://liat-mission-api.liatkaf2003.workers.dev/)

This is my individual Full Stack project for the Generative AI course at Bar-Ilan University. I designed it as a command center for the kinds of decisions I encounter in Technology Management. Each specialist offers a different perspective on a business or technology mission, and the dashboard shows the path from a button press to a server response.

- **Atlas**, Business Analyst, evaluates business options and trade-offs.
- **Nova**, Innovation Specialist, proposes concepts and experiments.
- **Orion**, Project Manager, plans milestones and tracks delivery risks.

The agents are educational simulations using authored scenarios. Choose **Launch Mission Control**, select a specialist and a mission, then press **Launch mission**. The dashboard shows progress, findings, metrics, and a suggested next step. Expand **Raw JSON response** to inspect the payload, use **Request flow** to follow each stage, or select **Reset session** to clear the session activity and statistics.

## How the application works

Cloudflare Pages serves HTML, CSS, and JavaScript. The browser requests the catalog from `GET /api/status` and posts the selected agent and mission IDs as JSON to `POST /api/missions` on a distinct Worker origin. The Worker validates requests and returns JSON with a request ID and timestamp, plus mission results or a structured error. CORS permits the dashboard to read the public API. The dashboard counts a mission as completed only after a valid successful response. [Architecture and request flow](diagram.md)

## Development status

The project and reviewed Phase 5 evidence were published at `d47ef760c49e7e9a7fd04e27e45823f1815215ef`. The Phase 6 review verified the public repository and read its production configuration. The deployment checks and external browser results are documented separately. [Public GitHub repository](https://github.com/liatkaf/L10-Fullstack) · [Deployment record](DEPLOYMENT.md) · [Independent requirements audit](AUDIT.md)

| Directory | Purpose |
| --- | --- |
| `site/` | Dashboard and configurable Worker URL |
| `worker/` | Cloudflare Worker module and simulation data |
| `dev/` | Dependency-free local HTTP harness |
| `tests/` | API, dashboard event, and browser test scripts |
| `local/` | Separate local tunnel demo page |
| `screens/` | Planned grading evidence |

## Run locally

From the project root with Node.js 24, start both loopback HTTP services. Press Ctrl+C to stop them.

```powershell
node dev/start.mjs
```

- Dashboard at http://127.0.0.1:4173/
- Worker status and mission catalog at http://127.0.0.1:8787/
- Mission endpoint at `POST http://127.0.0.1:8787/api/missions` with JSON such as `{"agentId":"atlas","missionId":"portfolio-review"}`

The harness serves the same Worker module over a separate HTTP port. The deployment script sets `productionWorkerOrigin` in `site/config.js` after verifying the deployed Worker.

In a second terminal, use a working Python installation to serve the standalone page at http://127.0.0.1:8000/.

```powershell
python -m http.server 8000 --bind 127.0.0.1 --directory local
```

## Run tests

```powershell
node --test tests/api.test.mjs tests/frontend.test.mjs
node tests/browser.mjs
```

All 24 tests passed in the Phase 5 rerun, including the launch link, all missions, API errors, CORS, request metadata, processing, safe text rendering, retry, and reset. Dashboard event tests use a minimal DOM fixture. The browser test checks 320, 360, 390, and 414 px. It timed out before accessing the Edge page runtime in Codex. The earlier user-verified desktop Nova mission predates the Phase 3 layout change. The recorded production smoke test passed during deployment. The Phase 5 rerun was blocked by the Codex network restriction.

## Deploy to Cloudflare

From a normal Windows PowerShell terminal, review and execute the script. Open the official Cloudflare authorization page if Wrangler needs OAuth. If the login can access multiple accounts, select the account for this assignment or pass its non-secret account ID with `-AccountId`.

```powershell
Set-Location -LiteralPath 'C:\Users\liatk\AI-Assignments\L10-Fullstack'
Get-Content -LiteralPath .\deploy-phase3.ps1
powershell.exe -NoProfile -File .\deploy-phase3.ps1
```

The script installs or reuses the official project-local Wrangler pinned to `4.173.1`. The first successful install generates `package-lock.json`. If the Cloudflare account has never used Workers, it may need a `workers.dev` subdomain configured in its Workers & Pages dashboard. The script checks both names in the selected account. It reuses only resources recorded by a prior run in that account. Be sure to keep the ignored `.wrangler/phase3-deployment.json` file for reruns.

The Worker is deployed and verified first. The script writes its verified URL to the frontend configuration, uploads `site/` to Cloudflare Pages on production branch `main`, and verifies both public services without credentials. On success it writes the permanent URLs, Wrangler version, and smoke results to `DEPLOYMENT.md`. Open the reported Pages URL in a browser and launch a mission to check actual rendering. The production HTTP tests check the assets and API, and the browser check covers their visible interaction.

Cloudflare Pages uses Direct Upload. [Pages Direct Upload](https://developers.cloudflare.com/pages/get-started/direct-upload/) [Worker workers.dev routing](https://developers.cloudflare.com/workers/configuration/routing/workers-dev/)

## Quick Tunnel experiment

Run this in normal Windows PowerShell from the project root with Python and cloudflared installed.

```powershell
powershell.exe -NoProfile -File .\run-tunnel-demo.ps1
```

The script binds Python to `127.0.0.1:8765` and exposes only `/hello.html`. Pass `-Port` to choose a different loopback port or `-LocalOnly` to verify the server without public exposure.

On cellular data, open the exact URL printed for the registered connector. Type `YES` when the script prompts if you saw and captured the stated result. The first prompt closes cloudflared and keeps Python running. The second prompt stops Python after the closed-page check. Keep the address bar visible in both captures. [Experiment procedure and results](TUNNEL.md)

The recorded run registered over QUIC. Liat reported that the public page opened on cellular. Windows could not resolve the public hostname during either automated check, while the script verified that loopback still returned HTTP 200 after cloudflared stopped. Liat later reported that the same URL showed “Website can't be reached” in an incognito browser over 5G at about 19:42 Israel time. That follow-up was after Python had exited. It does not replace the original inconclusive automated closure check. [Original log and follow-up](TUNNEL.md)

## Screenshot evidence

<!-- evidence-gallery:start -->

Tunnel-open screenshot missing. The open-page observation remains user-reported.

![Public Cloudflare Pages dashboard on a physical phone](screens/01-pages-mobile.jpeg)

![Public Cloudflare Worker JSON response](screens/02-worker-json.png)

![Mission button and Worker response](screens/03-mission-response.png)

![Later 5G incognito check showing the tunnel unavailable, with the address truncated](screens/05-tunnel-closed.jpeg)

![Supplemental desktop browser mobile emulation at 390 x 844 CSS pixels](screens/01-pages-mobile-emulated.png)

<!-- evidence-gallery:end -->

In a normal Windows PowerShell terminal, run `powershell.exe -NoProfile -File .\capture-evidence.ps1` to capture the real Worker JSON and mission response and check the layout at four mobile widths. Add `-WithTunnel` for an optional before-and-after capture of one new Quick Tunnel from the automated desktop browser. The capture log records actual methods and URLs. Physical-phone evidence remains separate. [Evidence collection details](screens/README.md)

## Troubleshooting and security

- Windows PowerShell 5.1 initially shadowed the actual native exit code with a local sentinel. The script now reads the global automatic variable. The normal PowerShell session also resolved Git's repository ownership trust and completed the Phase 1 push.
- Deployment initially stopped while PowerShell parsed npm's empty lockfile key and expected an undecorated CLI version string. The script now verifies package metadata with Node and handles Wrangler JSON independently of warning output.
- The tunnel script separates connector registration, HTTPS verification, and the phone observation. It reports DNS, TLS, timeouts, and HTTP failures separately and keeps a per-run evidence copy if the main file is locked.
- The public Worker uses fictional, server-owned data and requires no credentials. The browser renders backend strings as text. The tunnel server binds to loopback and serves one HTML route. OAuth state, credentials, binaries, dependencies, and raw operational logs stay outside the publication set.

## Reflection and limitations

Separating the browser, Worker, and tunnel made failures easier to interpret. A working connector did not establish that Windows could resolve its public address, and a local HTTP 200 could not prove mobile reachability. Keeping those observations separate made the experiment more useful than a single pass/fail result.

The specialist scenarios are deterministic and the dashboard stores activity only for the current session. Future improvements could include more varied scenarios, a longer session history, and browser-based accessibility checks on physical devices. The capture log verifies the production Worker response and the matching mission response from an external browser run. The closure photo shows a 5G incognito error and part of the tunnel hostname. The operator's follow-up identifies the full URL. [Capture log](screens/capture-log.md)

See the [requirements](PRD.md), [task plan](TASKS.md), [architecture](diagram.md), and [AI-assisted workflow](ai-usage.md).
