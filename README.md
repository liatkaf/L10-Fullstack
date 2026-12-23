# Liat's AI Mission Control

An individual Full Stack assignment for the Generative AI course at Bar-Ilan University. The planned site is a responsive, futuristic dashboard where visitors select a simulated specialist and run a business or technology management mission.

- **Atlas**, Business Analyst, evaluates business options and trade-offs.
- **Nova**, Innovation Specialist, proposes concepts and experiments.
- **Orion**, Project Manager, plans milestones and tracks delivery risks.

The agents are educational simulations. The frontend will call a separate Cloudflare Worker over HTTP and display its JSON response. A separate local HTML page will demonstrate how a Cloudflare Quick Tunnel exposes a Python HTTP server and what happens when the tunnel closes.

## Development status

Phase 1 planning documents are ready. GitHub publication is pending. Implementation, deployment, and evidence collection are scheduled for later phases.

| Planned directory | Purpose |
| --- | --- |
| `site/` | Public Cloudflare Pages frontend |
| `worker/` | Cloudflare Worker JSON API |
| `local/` | Separate local tunnel demo page |
| `screens/` | Authentic screenshots from verification |

See the [requirements](PRD.md), [task plan](TASKS.md), [architecture](diagram.md), and [AI-assisted workflow](ai-usage.md).
