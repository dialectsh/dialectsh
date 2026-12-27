# SPDX-License-Identifier: MIT
from io import BytesIO
from http.server import BaseHTTPRequestHandler, SimpleHTTPRequestHandler
from tempfile import TemporaryDirectory

class Peer:
    def __init__(self, data):
        self.input = BytesIO(data)
        self.output = BytesIO()

    def makefile(self, mode, *args):
        return self.input if mode == "rb" else self.output

    def sendall(self, data):
        self.output.write(data)

class Echo(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        data = self.rfile.read(int(self.headers["Content-Length"]))
        self.send_response(201)
        self.send_header("Content-Length", len(data))
        self.end_headers()
        self.wfile.write(data.upper())

class Files(SimpleHTTPRequestHandler):
    def log_message(self, *args):
        pass

def run(cls, request, **kw):
    peer = Peer(request)
    cls(peer, ("127.0.0.1", 9000), None, **kw)
    head, body = peer.output.getvalue().split(b"\r\n\r\n")
    print(head.splitlines()[0], body)

run(Echo, b"POST / HTTP/1.0\r\nContent-Length: 3\r\n\r\nabc")
with TemporaryDirectory() as d:
    with open(d + "/index.html", "wb") as f:
        f.write(b"hello")
    run(Files, b"GET / HTTP/1.0\r\n\r\n", directory=d)
    run(Files, b"HEAD /index.html HTTP/1.0\r\n\r\n", directory=d)

with TemporaryDirectory() as d:
    # a packed file is sent as that, not as what is in it
    for name in ("a.tar.gz", "a.GZ", "a.svg.gz", "a.Z", "a.tar.bz2", "a.xz"):
        with open(d + "/" + name, "wb") as f:
            f.write(b"x")
        peer = Peer(b"GET /" + name.encode() + b" HTTP/1.0\r\n\r\n")
        Files(peer, ("127.0.0.1", 9000), None, directory=d)
        lines = peer.output.getvalue().lower().splitlines()
        print(name, *[line for line in lines if line.startswith(b"content-type")])
