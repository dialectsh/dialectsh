# SPDX-License-Identifier: MIT
from http.client import HTTPConnection
class Sink:
    def __init__(self):
        self.data = b''
    def sendall(self, b):
        self.data += b
c = HTTPConnection('127.0.0.1')
c.sock = Sink()
c.putrequest('POST', '/')
c.putheader('Transfer-Encoding', 'chunked')
c.endheaders(b'abc', encode_chunked=True)
print(c.sock.data.split(b'\r\n\r\n', 1)[1])
