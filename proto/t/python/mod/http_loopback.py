# SPDX-License-Identifier: MIT
# http.server on the loopback, port 0: HTTPServer.serve_forever in a thread, urllib.request from the main thread,
# GET, POST, an error status, SimpleHTTPRequestHandler on a directory, ThreadingHTTPServer, the request log
import io
import os
import sys
import tempfile
import threading
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, HTTPServer, SimpleHTTPRequestHandler, ThreadingHTTPServer

log = []

class Handler(BaseHTTPRequestHandler):
    def log_message(self, format, *args):
        log.append(format % args)

    def do_GET(self):
        if self.path == "/missing":
            self.send_error(404)
            return
        body = ("GET %s from %s via %s" % (self.path, self.client_address[0], self.headers["X-Test"])).encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        data = self.rfile.read(int(self.headers["Content-Length"]))
        self.send_response(201)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data.upper())

def serve(server):
    t = threading.Thread(target=server.serve_forever, kwargs={"poll_interval": 0.02})
    t.start()
    return t

server = HTTPServer(("127.0.0.1", 0), Handler)
host, port = server.server_address
print(host, port > 0, server.server_port == port, server.allow_reuse_address)
runner = serve(server)
base = "http://127.0.0.1:%d" % port
request = urllib.request.Request(base + "/a?b=c", headers={"X-Test": "urllib"})
with urllib.request.urlopen(request) as r:
    print(r.status, r.headers["Content-Type"], r.read())
with urllib.request.urlopen(urllib.request.Request(base + "/up", data=b"payload", method="POST")) as r:
    print(r.status, r.read())
try:
    urllib.request.urlopen(base + "/missing")
except urllib.error.HTTPError as e:
    print("error", e.code)
server.shutdown()
runner.join()
server.server_close()
print(log)

with tempfile.TemporaryDirectory() as d:
    with open(os.path.join(d, "index.html"), "wb") as f:
        f.write(b"<p>index</p>")
    with open(os.path.join(d, "data.txt"), "wb") as f:
        f.write(b"some text")

    class Files(SimpleHTTPRequestHandler):
        def __init__(self, *args, **kwargs):
            super().__init__(*args, directory=d, **kwargs)

    saved, sys.stderr = sys.stderr, io.StringIO()
    with ThreadingHTTPServer(("127.0.0.1", 0), Files) as server:
        print(server.daemon_threads)
        runner = serve(server)
        base = "http://127.0.0.1:%d" % server.server_port
        for path in ["/", "/data.txt"]:
            with urllib.request.urlopen(base + path) as r:
                print(path, r.status, r.headers["Content-Type"], r.read())
        server.shutdown()
        runner.join()
    lines = sys.stderr.getvalue().splitlines()
    sys.stderr = saved
    print([line.split("] ", 1)[1] for line in lines], all(line.startswith("127.0.0.1 - - [") for line in lines))
