# Planned architecture

```mermaid
flowchart LR
    Browser["Visitor's browser"] -->|Loads dashboard| Pages["Cloudflare Pages · pages.dev"]
    Browser -->|HTTPS mission request| Worker["Cloudflare Worker · workers.dev"]
    Worker -->|JSON result or error| Browser
    Demo["Demo visitor's browser"] -->|Temporary HTTPS URL| Tunnel["Cloudflare Quick Tunnel"]
    Tunnel --> Python["Local Python HTTP server"]
    Python -->|Serves HTML| Local["Separate local page"]
```

The dashboard JavaScript will send the selected agent and mission to the Worker. The Worker will generate the simulated result and return JSON. The dashboard will reflect the request state, display the response, and update the activity log and statistics.

The tunnel will forward requests to the local Python HTTP server for the duration of the demo. The verification will open the same temporary URL before and after closing the tunnel. The Pages and Worker deployments will remain independent of this demo.
