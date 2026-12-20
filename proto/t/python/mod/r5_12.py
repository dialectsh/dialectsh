# SPDX-License-Identifier: MIT
from http.server import BaseHTTPRequestHandler
import io
class Conn:
    def makefile(self, mode, *args):
        return io.BytesIO(request if mode == "rb" else b"")
class Handler(BaseHTTPRequestHandler):
    wbufsize = 1
    def send_error(self, code, *args):
        print(int(code))
    def do_GET(self):
        print('GET', self.path)
request = b'GET / HTTP/2.0\r\n\r\n'
Handler(Conn(), ('127.0.0.1', 1), None)
