#!/usr/bin/env python3
"""A tiny stand-in for an installation's /api/content/v1, for the transport tests in CI: serves the fixtures of
test/fixtures on 127.0.0.1 (port from argv, default 8090), with ETag and 304 for If-None-Match."""
import http.server
import pathlib
import sys

FIXTURES = pathlib.Path(__file__).resolve().parent / "fixtures"
SCHEMA = "da5fb4df49c5"
ROUTES = {
    "/api/content/v1/content/57": ("content.json", '"c57-1"'),
    "/api/content/v1/locations/2/children": ("page.json", '"l2-1"'),
    "/api/content/v1/version": ("version.json", '"v-1"'),
}


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def send(self, status, body=b"", headers=None):
        self.send_response(status)
        for name, value in (headers or {}).items():
            self.send_header(name, value)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        path = self.path.split("?", 1)[0]
        if self.headers.get("Accept", "").find("application/json") < 0:
            return self.send(406)
        route = ROUTES.get(path)
        if not route:
            body = (FIXTURES / "not-found.json").read_bytes()
            return self.send(404, body, {"Content-Type": "application/problem+json", "X-Request-Id": "req-4711"})
        name, etag = route
        headers = {"ETag": etag, "X-Exponential-Schema": SCHEMA, "X-Exponential-Cache-Tags": "c57,l59",
                   "X-Request-Id": "req-1", "X-Seen-Query": self.path.partition("?")[2],
                   "X-Seen-Authorization": self.headers.get("Authorization", "")}
        if self.headers.get("If-None-Match") == etag:
            return self.send(304, b"", headers)
        headers["Content-Type"] = "application/json"
        self.send(200, (FIXTURES / name).read_bytes(), headers)

    def log_message(self, *args):
        pass


port = int(sys.argv[1]) if len(sys.argv) > 1 else 8090
http.server.ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
