# SPDX-License-Identifier: MIT
# socketserver on the loopback: TCPServer.handle_request with a client in a thread, ThreadingTCPServer.serve_forever
# with several clients, shutdown from the main thread, handle_error, UnixStreamServer
import os
import socket
import socketserver
import tempfile
import threading

class Echo(socketserver.StreamRequestHandler):
    def handle(self):
        line = self.rfile.readline()
        self.wfile.write(b"echo " + line.upper())

def ask(address, data, family=socket.AF_INET):
    with socket.socket(family) as c:
        c.connect(address)
        c.sendall(data)
        c.shutdown(socket.SHUT_WR)
        out = b""
        while True:
            chunk = c.recv(4096)
            if not chunk:
                return out
            out += chunk

with socketserver.TCPServer(("127.0.0.1", 0), Echo) as server:
    address = server.server_address
    print(address[0], address[1] > 0, server.socket.getsockname() == address)
    results = []
    t = threading.Thread(target=lambda: results.append(ask(address, b"one\n")))
    t.start()
    server.handle_request()
    t.join()
    print(results)
    server.timeout = 0.05
    timed = []
    server.handle_timeout = lambda: timed.append("timed out")
    server.handle_request()
    print(timed)

class Slow(socketserver.BaseRequestHandler):
    def handle(self):
        data = self.request.recv(100)
        threading.Event().wait(0.05)
        self.request.sendall(data[::-1])

server = socketserver.ThreadingTCPServer(("127.0.0.1", 0), Slow)
print(server.daemon_threads, server.block_on_close)
runner = threading.Thread(target=server.serve_forever, kwargs={"poll_interval": 0.02})
runner.start()
answers = {}
clients = [threading.Thread(target=lambda n=n: answers.__setitem__(n, ask(server.server_address, b"abc%d" % n)))
           for n in range(4)]
for c in clients:
    c.start()
for c in clients:
    c.join()
print(sorted(answers.items()))
server.shutdown()
runner.join()
server.server_close()
print(server.socket.fileno())

class Broken(socketserver.BaseRequestHandler):
    def handle(self):
        raise ValueError("handler failed")

class Quiet(socketserver.TCPServer):
    allow_reuse_address = True
    def handle_error(self, request, client_address):
        import sys
        print("handle_error", client_address[0], sys.exc_info()[0].__name__)

with Quiet(("127.0.0.1", 0), Broken) as server:
    t = threading.Thread(target=ask, args=(server.server_address, b"x"))
    t.start()
    server.handle_request()
    t.join()

with tempfile.TemporaryDirectory() as d:
    path = os.path.join(d, "sock")
    with socketserver.UnixStreamServer(path, Echo) as server:
        print(server.server_address == path)
        t = threading.Thread(target=lambda: print(ask(path, b"unix\n", socket.AF_UNIX)))
        t.start()
        server.handle_request()
        t.join()
