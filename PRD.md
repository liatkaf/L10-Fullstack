# Liat's AI Mission Control

## Project concept

A creative, futuristic, responsive personal website for the individual L10 Full Stack assignment in the Generative AI course at Bar-Ilan University. It demonstrates how simulated specialist AI agents handle technology management and business missions.

## Simulated specialists

| Agent | Specialization | Proposed appearance | Mission capabilities |
| --- | --- | --- | --- |
| Atlas | Business Analyst | Amber palette and analytical charts | Summarize business metrics, compare options, and identify trade-offs. |
| Nova | Innovation Specialist | Violet palette and orbital motifs | Generate concept options and propose experiments. |
| Orion | Project Manager | Teal palette and timeline motifs | Draft milestones, map dependencies, and flag delivery risks. |

Give each specialist a distinctive identity, visual appearance, specialization, and mission capabilities.

## Creative experience

- Futuristic mission control dashboard with responsive desktop and mobile layouts.
- Interactive agent selection, mission selection, and mission execution.
- Animated mission states and clear loading, success, and error feedback.
- Dynamic mission activity log, mission statistics, and a raw JSON response viewer.
- Visual explanation of frontend–backend communication.

## Mandatory lecturer requirements

1. Host the frontend publicly on Cloudflare Pages at a `pages.dev` URL.
2. Host the backend separately on Cloudflare Workers at a `workers.dev` URL.
3. Send real HTTP requests from the frontend to the backend.
4. Generate JSON responses in the backend.
5. Display server responses when visitors use interactive website buttons.
6. Create a separate local HTML page.
7. Serve the local page using a local Python HTTP server.
8. Demonstrate a Cloudflare Quick Tunnel to the local server.
9. Verify that the same public tunnel URL becomes unavailable after the tunnel closes.
10. Publish the complete project in a public GitHub repository.
11. Keep both permanent Cloudflare URLs accessible during grading.
12. Collect five authentic screenshots.
    - Public website opened on a mobile phone.
    - Worker JSON response.
    - Working frontend button and server response.
    - Local page accessible through the Quick Tunnel.
    - The same URL inaccessible after tunnel closure.
13. Provide a README with explanations, analysis, insights, URLs, and screenshots.
14. Explain the architecture in `diagram.md`.
15. Document the AI-assisted workflow in `ai-usage.md`.
16. Keep secrets, credentials, and `cloudflared.exe` out of Git.

## Integrity

Label the agents as educational simulations and describe their capabilities accurately. Capture results and screenshots from actual execution. Phase 1 covers initialization, planning, and GitHub setup.
