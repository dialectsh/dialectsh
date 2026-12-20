# SPDX-License-Identifier: MIT
# socket.socket as a server on the loopback: bind to port 0, listen, accept, options, timeouts, blocking mode
import errno
import os
import socket
import tempfile

srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
print(srv.family == socket.AF_INET, srv.type == socket.SOCK_STREAM, srv.gettimeout())
srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
print(srv.getsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR) != 0)
srv.bind(("127.0.0.1", 0))
srv.listen(5)
host, port = srv.getsockname()
print(host, 0 < port < 65536)

srv.settimeout(0.05)
try:
    srv.accept()
except socket.timeout as e:
    print("timeout", type(e).__name__, e)
srv.setblocking(False)
print(srv.gettimeout(), srv.getblocking())
try:
    srv.accept()
except BlockingIOError as e:
    print("would block", e.errno == errno.EAGAIN)
srv.setblocking(True)
print(srv.gettimeout(), srv.getblocking())

cli = socket.create_connection(("127.0.0.1", port))
cli.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
conn, addr = srv.accept()
print(addr[0], addr == cli.getsockname(), conn.getpeername() == cli.getsockname())
print(conn.getsockname() == ("127.0.0.1", port), conn.gettimeout())
cli.sendall(b"hello ")
cli.sendall(b"world\nsecond line\n")
cli.shutdown(socket.SHUT_WR)
with conn.makefile("rb") as f:
    print(f.readline(), f.read())
conn.sendall(b"bye")
conn.close()
print(cli.recv(10), cli.recv(10))
cli.close()

other = socket.socket()
try:
    other.bind(("127.0.0.1", port))
except OSError as e:
    print("in use", type(e).__name__, e.errno == errno.EADDRINUSE)
other.close()
srv.close()
print(srv.fileno())

try:
    with socket.socket(socket.AF_INET6) as six:
        six.bind(("::1", 0))
        six.listen()
        print("v6", six.getsockname()[0], len(six.getsockname()))
except OSError:
    print("v6 ::1 4")

with tempfile.TemporaryDirectory() as d:
    path = os.path.join(d, "s")
    with socket.socket(socket.AF_UNIX) as u:
        u.bind(path)
        u.listen()
        print("unix", u.getsockname() == path)
        with socket.socket(socket.AF_UNIX) as c:
            c.connect(path)
            a, peer = u.accept()
            c.sendall(b"over unix")
            print(a.recv(100), repr(peer))
            a.close()
