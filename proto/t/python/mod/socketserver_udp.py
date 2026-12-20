# SPDX-License-Identifier: MIT
import os, socket, socketserver as s, tempfile, threading
print(issubclass(s.DatagramRequestHandler, s.BaseRequestHandler))
print(issubclass(s.ThreadingUDPServer, s.UDPServer), s.UDPServer.socket_type == 2)
class Echo(s.DatagramRequestHandler):
    def handle(self):
        self.wfile.write(self.rfile.read().upper())
def run(server, family, address):
    with server:
        t = threading.Thread(target=server.serve_forever, kwargs={"poll_interval": 0.05})
        t.start()
        c = socket.socket(family, socket.SOCK_DGRAM)
        if address:
            c.bind(address)
        c.settimeout(5)
        c.sendto(b"ping", server.server_address)
        print(c.recvfrom(100)[0])
        server.shutdown()
        t.join()
        c.close()
run(s.ThreadingUDPServer(("127.0.0.1", 0), Echo), socket.AF_INET, None)
run(s.UDPServer(("127.0.0.1", 0), Echo), socket.AF_INET, None)
with tempfile.TemporaryDirectory() as d:
    run(s.UnixDatagramServer(os.path.join(d, "srv"), Echo), socket.AF_UNIX, os.path.join(d, "cli"))
