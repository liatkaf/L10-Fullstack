# Phase 3 deployment

- Verified at 2026-12-23 14:22:57 UTC
- Cloudflare Pages production site on main at https://liat-ai-mission-control.pages.dev/
- Cloudflare Worker at https://liat-mission-api.liatkaf2003.workers.dev/
- Project-local Wrangler 4.173.1 with verified package-lock.json
- Local automated tests passed
- Anonymous production requests verified Pages HTML and assets, exact Worker configuration, six missions, three invalid requests, request metadata, and Pages CORS.
- Live browser rendering and the Quick Tunnel are outside this automated deployment report.

The later external browser run verified the live Worker JSON, the Nova mission response rendered by Pages, and mobile emulation at 320, 360, 390, and 414 CSS pixels. The Phase 6 review accessed the published GitHub configuration. Fresh probes from the Codex shell could not connect to either production host. The earlier successful results remain recorded separately. [External capture log](screens/capture-log.md)
