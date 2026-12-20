# SPDX-License-Identifier: MIT
import logging, logging.handlers, socket
class Sink:
    def __init__(self, *args):
        pass
    def sendto(self, data, address):
        print(data, address)
    def close(self):
        pass
def unavailable(*args):
    raise socket.gaierror("offline")
def resolved(*args):
    return [(socket.AF_INET, socket.SOCK_DGRAM, 17, "", ("127.0.0.1", 514))]
socket.getaddrinfo = unavailable
h = logging.handlers.SysLogHandler(("log", 514))
print(h.socket is None)
socket.socket = Sink
socket.getaddrinfo = resolved
h.append_nul = []
h.ident = "app "
r = logging.LogRecord("n", 40, "", 1, "café", (), None)
h.emit(r)
h.close()
h.emit(r)
h.close()
