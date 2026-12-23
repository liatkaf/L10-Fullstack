# Screenshot evidence

Four required captures and one supplemental mobile-emulation image were reviewed. The two phone JPEGs were renamed without changing their bytes.

| Filename | Capture |
| --- | --- |
| `01-pages-mobile.jpeg` | The public Pages dashboard on a physical phone, with the address visible. |
| `02-worker-json.png` | The public Worker URL with its JSON response. |
| `03-mission-response.png` | A completed dashboard mission with the Worker result visible. |
| `04-tunnel-open.png` | Missing. The open-page observation was user-reported. |
| `05-tunnel-closed.jpeg` | The later 5G incognito error with the tunnel hostname partially visible. |

Use the same temporary URL in both tunnel frames. [Tunnel procedure and results](../TUNNEL.md)

## Automated captures

Run `capture-evidence.ps1` from normal Windows PowerShell. Playwright uses a fresh context in the installed desktop browser and saves screenshots of the actual page content. Browser chrome and the address bar are outside the captured viewport. The script records each captured URL, method, and timestamp in `capture-log.md`.

- `02-worker-json.png` and `03-mission-response.png` can be supplied by the automated workflow.
- `01-pages-mobile-emulated.png` is supplemental desktop browser emulation.
- `04-tunnel-open-browser.png` and `05-tunnel-closed-browser.png` are reserved for supplemental desktop captures, which are absent from this submission.

The script preserves existing captures. It verifies the request and visible mission output before saving the mission image, and requires an actual unavailable HTTP response at the identical URL before saving the closed desktop tunnel image. Review all files before publication. [Playwright browser documentation](https://playwright.dev/docs/browsers)
