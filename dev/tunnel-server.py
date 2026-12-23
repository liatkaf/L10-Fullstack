"""Loopback server with exactly one public route for the Quick Tunnel demo."""

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import socket
import sys


class LoopbackServer(ThreadingHTTPServer):
    allow_reuse_address = False

    def server_bind(self):
        if hasattr(socket, "SO_EXCLUSIVEADDRUSE"):
            self.socket.setsockopt(socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1)
        super().server_bind()


def main():
    page_path = Path(__file__).resolve().parents[1] / "local" / "hello.html"
    page = page_path.read_bytes()

    class LocalPage(BaseHTTPRequestHandler):
        def send_page(self, include_body):
            if self.path != "/hello.html":
                self.send_error(404)
                return

            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(page)))
            self.send_header("Cache-Control", "no-store, max-age=0")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.send_header(
                "Content-Security-Policy",
                "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; "
                "base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
            )
            self.end_headers()
            if include_body:
                self.wfile.write(page)

        def do_GET(self):
            self.send_page(include_body=True)

        def do_HEAD(self):
            self.send_page(include_body=False)

        def log_message(self, format, *args):
            # Public requests are never written to the local run log.
            pass

    with LoopbackServer(("127.0.0.1", int(sys.argv[1])), LocalPage) as server:
        server.serve_forever()


if __name__ == "__main__":
    main()
