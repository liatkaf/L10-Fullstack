# L10 independent submission audit

This review uses the lecturer requirements enumerated in the Phase 6 brief and the original assignment requirements transcribed in PROMPTS.md. The standalone lecturer handout and grading rubric were unavailable in the project, so wording beyond those sources and point allocations could not be verified.

| Requirement | Status | Evidence |
| --- | --- | --- |
| Public personal website on Cloudflare Pages | PASS | The physical-phone screenshot shows the production `pages.dev` address, the personal introduction, and the dashboard. The deployment record identifies Pages Direct Upload on `main`. |
| Separate public Cloudflare Worker returning JSON | PASS | The deployment and external browser capture records show anonymous HTTP 200 JSON at the separate `workers.dev` address. The desktop capture contains the catalog payload. |
| Real frontend-to-backend HTTP and JSON | PASS | The published configuration points to the Worker. The external capture log correlates the production POST with the response request ID rendered in the dashboard. Local tests exercise separate HTTP origins and CORS preflight. |
| Working interactive buttons | PASS | The Nova Concept Sprint capture shows the launch button, completed status, findings, and raw JSON. Local tests cover actual requests, loading, errors, retry, and reset. |
| Separate local HTML page and local Python HTTP server | PASS | The standalone page exists. The audit reran the loopback-only server and received HTTP 200 for the exact page and HTTP 404 for unrelated paths. |
| Quick Tunnel opening and closure | PARTIAL | The connector registered over QUIC and was stopped. Python still answered on loopback afterward. The open page was user-reported. Both Windows public probes failed DNS resolution. The later cellular error screenshot shows only part of the hostname. |
| Five specified screenshots | PARTIAL | Four specified captures are available. The tunnel-open screenshot is missing. The supplemental mobile emulation is labeled separately. |
| Permanent Pages and Worker URLs accessible during grading | PARTIAL | Both were verified during deployment and during external capture. The audit's fresh HTTPS probes could not connect from Codex, and future availability during grading cannot be independently confirmed now. |
| Complete public GitHub repository | PASS | The connector confirms public visibility. It retrieved the production config at the published commit and from remote `main`. Local `HEAD` and the local upstream tracking ref match the supplied publication commit. The screenshot shortfall is scored separately. |
| README explanations, analysis, insights, URLs, and evidence | PASS | The README explains use, architecture, deployment, troubleshooting, and reflection. It embeds available evidence and states the missing capture. |
| Architecture diagram and AI workflow record | PASS | The separate diagram and AI usage record describe the actual services, development process, and limitations. |
| Security and absence of prohibited files | PASS | The tracked and candidate files were audited for prohibited paths and recognizable credential patterns. Responses are rendered as text. The tunnel server serves one route and binds to loopback. |
| Originality, creativity, and AI-assisted workflow | PASS | The orbital graphic, specialist identities, six authored scenarios, telemetry, and request visualization demonstrate creative implementation. The project accurately labels the agents as simulations and documents Codex involvement. |

## Assessment

The audit passed 24 of 24 local automated tests. A separate loopback-only Python run returned the intended HTTP 200 and rejected unrelated paths with HTTP 404. The Codex Edge run timed out before page inspection, and direct HTTPS requests to both production hosts failed from the shell. The external deployment and browser results remain the evidence for production operation. The source audit covered 40 candidate paths and found no recognizable credentials or prohibited files.

The follow-up audit is prepared locally. Git could not write `.git/index.lock` in Codex and the shell could not contact GitHub. The existing public Phase 5 publication remains available. No tunnel was opened and no service was redeployed during this audit.

The clearest likely deduction is the missing mandatory tunnel-open screenshot. Tunnel evidence also falls short of a fully reproducible before-and-after comparison. The closure frame shows 5G and the browser error, but the address is truncated. Liat reported using the same URL, and the separate loopback check verified the local server stayed available after cloudflared stopped. Neither observation converts the inconclusive Windows DNS probes into a successful automated public closure test.

The dashboard exceeds the minimum interaction requirement with six distinct scenarios, explicit loading and error states, a raw JSON viewer, request metadata, and a session reset. Technical limits include deterministic data, in-memory activity, wildcard CORS for the intentionally public demo API, reliance on modern browser APIs, and no application-level request-body size cap. These are optional improvements for this assignment. The limitations and current evidence do not justify a production redeployment.

**Recommended self-assessment: 90/100.** The deployed application, public repository, documentation, and most evidence are strong. The missing mandatory screenshot and partial independent proof of the tunnel warrant a material deduction. This is an estimate without a lecturer rubric.
