# Quick Tunnel experiment

The first external attempt served the exact local page, generated a Quick Tunnel URL, and registered a QUIC connection. The automated public HTTPS check failed, and the original script could not append the report. The recorded retry below preserves the Windows DNS failures and the separately reported cellular observation.

The corrected script records automated and user-reported cellular observations separately. It saves a per-run report beside the ignored logs before appending it here. A `-LocalOnly` run exercises the Python server without creating a tunnel or adding a live-run entry.

## Verified offline

Windows PowerShell 5.1 ran the local-only script successfully. The loopback URL returned HTTP 200 with the exact page bytes. The directory, previous index, project document, and URL-encoded traversal probes returned HTTP 404. A separate occupied-port test left the existing listener running. Stopping one test child left the other Python server responding. Offline fixtures verified URL parsing, bounded closure checks, and rejection of inconclusive failures. A JavaScript check verified that the UTC clock updated.

## Why access is temporary

Cloudflare Quick Tunnel allocates a temporary `trycloudflare.com` hostname and forwards HTTPS requests through the running cloudflared process to the local server. Stopping cloudflared removes that connection. The Python server can still answer on loopback after the public address stops serving the page. [Cloudflare Quick Tunnels](https://developers.cloudflare.com/tunnel/get-started/quick-tunnels/)

## Scope and security

The Python server binds only to `127.0.0.1` and serves the reviewed `local/hello.html` route. It rejects directory browsing and other paths. The page has no external dependencies or private information. Anyone who has an active Quick Tunnel URL can reach the page. Keep the URL open only for the demonstration.

The script checks the served content against the local file's SHA-256 digest. It closes only the cloudflared process it started and checks the original public URL while Python still responds. Two consecutive qualifying HTTP responses establish automated closure. A timeout or transport failure alone is inconclusive. If the computer cannot verify the public URL after registration, use cellular data to check it and record the result at the prompt.

Cloudflared uses outbound UDP 7844 for QUIC or TCP 7844 for HTTP/2. If startup fails with a QUIC error, the script can retry once using HTTP/2. Use the URL announced by the registered attempt. Use `-Protocol http2` to select HTTP/2 directly if UDP is unavailable. The transport choice does not change system security settings. [Cloudflare connectivity checks](https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/troubleshoot-tunnels/connectivity-prechecks/)

## Phone evidence

Tunnel-open screenshot missing. The open-page observation remains user-reported.

The supplied [closure screenshot](screens/05-tunnel-closed.jpeg) shows 19:42, 5G, incognito mode, and “Website can’t be reached.” The visible address ends in `uns-cup.trycloudflare.com`. The full hostname and path are not visible, so the exact URL comes from Liat's follow-up and the experiment log.

## Quick Tunnel run

- Experiment started at 2026-12-23T17:37:36.2495519+00:00
- Experiment ended at 2026-12-23T17:40:17.4318106+00:00
- Loopback http://127.0.0.1:8765/hello.html returned HTTP 200 with the exact demo page.
- Temporary public URL reported by cloudflared: https://avatar-paragraph-runs-cup.trycloudflare.com/hello.html
- cloudflared registered using quic on outbound port 7844.
- Automated public open check at 2026-12-23T17:38:47.9458833+00:00: DNS resolution failed. Verified exact page: False.
- Manual cellular open check (user-reported): page loaded and screenshot captured.
- The cloudflared process started by this run exited at 2026-12-23T17:39:18.6261664+00:00.
- Loopback immediately after tunnel shutdown: HTTP 200 with the exact demo page.
- Automated closure check: inconclusive. Closure could not be confirmed with two consecutive unavailable responses. Last result: DNS resolution failed.
- Loopback still returned HTTP 200 with the exact demo page after the public closure check.
- Manual cellular closure check (user-reported): unconfirmed.
- Stopped during Finish the demonstration. The experiment is incomplete because an open or closed check remains unconfirmed.
- The Python process started by this run exited at 2026-12-23T17:40:17.4124949+00:00.

## Follow-up cellular observation

Liat reported opening the same URL in an incognito mobile browser over 5G at approximately 19:42 Israel time on December 23, 2026 (17:42 UTC). She saw “Website can't be reached” and captured the screen. The original run log separately records the earlier cellular open confirmation, failed Windows DNS probes, local HTTP 200 after cloudflared stopped, and an unconfirmed closure prompt. The later observation occurred after the script had stopped Python. It does not establish that Python was running at the time of the phone capture.
