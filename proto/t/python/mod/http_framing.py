# SPDX-License-Identifier: MIT
from io import BytesIO
from http.client import HTTPResponse, HTTPConnection, IncompleteRead, responses

class Socket:
    def __init__(self, data):
        self.data = BytesIO(data)

    def makefile(self, mode):
        return self.data

    def sendall(self, data):
        print(data.split(b"\r\n")[0])

    def close(self):
        pass

body = b"HTTP/1.1 200 OK\r\nX: 1\r\nX: 2\r\nContent-Length: 5\r\n\r\na\nbcd"
c = HTTPConnection("localhost:9000")
c.sock = Socket(body)
c.request("GET", "/test")
r = c.getresponse()
print(r.status, r.reason, r.version, r.getheaders(), r.getheader("x"))
print(r.readline(), r.read(1), r.read(), r.isclosed())
print(responses[404])
r = HTTPResponse(Socket(b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n3\r\nabc\r\n2\r\nde\r\n0\r\n\r\n"))
r.begin()
print(r.chunked, r.read(4), r.read())
r = HTTPResponse(Socket(body[:-2]))
r.begin()
try:
    r.read()
except IncompleteRead as e:
    print(e.partial, e.expected)

class Recorder:
    def __init__(self):
        self.sent = b""

    def sendall(self, data):
        self.sent += data

c = HTTPConnection("example.org")
c.sock = Recorder()
c.request("POST", "/upload", [b"abc", b"", b"x"], encode_chunked=True)
print(c.sock.sent)
