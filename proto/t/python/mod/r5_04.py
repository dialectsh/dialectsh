# SPDX-License-Identifier: MIT
from http.client import HTTPResponse, IncompleteRead
import io
class Conn:
    def makefile(self, mode):
        return io.BytesIO(b'HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nab')
r = HTTPResponse(Conn())
r.begin()
try:
    print(r.read(5))
except IncompleteRead:
    print('IncompleteRead')
