#!/usr/bin/env python3
"""Minimal multi-threaded HTTP/CONNECT proxy on 172.16.42.2:18080 for S10 apt."""
import http.server
import socket
import socketserver
import select
import urllib.request
import urllib.error

BIND_ADDR = ("172.16.42.2", 18080)


class ProxyHandler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):
        pass

    def _handle_http(self):
        url = self.path
        headers = {k: v for k, v in self.headers.items()
                   if k.lower() not in ("proxy-connection", "connection", "keep-alive")}
        req = urllib.request.Request(url, headers=headers, method=self.command)
        try:
            with urllib.request.urlopen(req, timeout=60) as resp:
                self.send_response(resp.status)
                for k, v in resp.getheaders():
                    if k.lower() in ("transfer-encoding", "connection", "keep-alive"):
                        continue
                    self.send_header(k, v)
                self.send_header("Connection", "close")
                self.end_headers()
                while True:
                    chunk = resp.read(65536)
                    if not chunk:
                        break
                    self.wfile.write(chunk)
        except urllib.error.HTTPError as e:
            self.send_response(e.code)
            for k, v in e.headers.items():
                if k.lower() in ("transfer-encoding", "connection"):
                    continue
                self.send_header(k, v)
            self.send_header("Connection", "close")
            self.end_headers()
            body = e.read()
            if body:
                self.wfile.write(body)
        except Exception as e:
            self.send_error(502, str(e))

    do_GET = _handle_http
    do_HEAD = _handle_http

    def do_CONNECT(self):
        host, _, port = self.path.partition(":")
        port = int(port or 443)
        try:
            upstream = socket.create_connection((host, port), timeout=30)
        except Exception as e:
            self.send_error(502, str(e))
            return
        self.send_response(200, "Connection Established")
        self.end_headers()
        conns = [self.connection, upstream]
        try:
            while True:
                r, _, _ = select.select(conns, [], [], 60)
                if not r:
                    break
                for s in r:
                    data = s.recv(65536)
                    if not data:
                        return
                    (upstream if s is self.connection else self.connection).sendall(data)
        finally:
            upstream.close()


class ThreadedServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = True


if __name__ == "__main__":
    srv = ThreadedServer(BIND_ADDR, ProxyHandler)
    print(f"Proxy listening on {BIND_ADDR}", flush=True)
    srv.serve_forever()
