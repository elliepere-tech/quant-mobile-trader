#!/usr/bin/env python3
"""Local preview_web server on port 8899 with same-origin proxy to 106 gateway."""
import http.server
import socketserver
import urllib.request
import urllib.error
from pathlib import Path

ROOT = Path(__file__).resolve().parent
TARGET = "http://106.15.124.217:8766"


class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=str(ROOT), **kwargs)

    def _proxy(self, method: str):
        sub = self.path[len("/hub_proxy"):]
        if not sub.startswith("/"):
            sub = "/" + sub
        url = TARGET + sub
        length = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(length) if length > 0 else None
        headers = {"Accept-Encoding": "gzip"}
        if self.headers.get("Content-Type"):
            headers["Content-Type"] = self.headers["Content-Type"]
        if self.headers.get("Authorization"):
            headers["Authorization"] = self.headers["Authorization"]
        req = urllib.request.Request(url, data=body, headers=headers, method=method)
        try:
            with urllib.request.urlopen(req, timeout=15) as resp:
                data = resp.read()
                self.send_response(resp.status)
                self.send_header("Content-Type", resp.headers.get("Content-Type", "application/json"))
                if resp.headers.get("Content-Encoding"):
                    self.send_header("Content-Encoding", resp.headers.get("Content-Encoding"))
                self.send_header("Cache-Control", "no-store")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)
        except urllib.error.HTTPError as e:
            data = e.read()
            self.send_response(e.code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
        except Exception as e:
            err = f'{{"ok":false,"error":"{e}"}}'.encode("utf-8")
            self.send_response(502)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(err)))
            self.end_headers()
            self.wfile.write(err)

    def do_GET(self):
        if self.path.startswith("/hub_proxy"):
            return self._proxy("GET")
        return super().do_GET()

    def do_POST(self):
        if self.path.startswith("/hub_proxy"):
            return self._proxy("POST")
        self.send_error(405)

    def log_message(self, fmt, *args):
        pass


class ReuseTCPServer(socketserver.ThreadingMixIn, socketserver.TCPServer):
    allow_reuse_address = True


if __name__ == "__main__":
    with ReuseTCPServer(("", 8899), Handler) as httpd:
        print("preview_web + hub_proxy listening on :8899", flush=True)
        httpd.serve_forever()
