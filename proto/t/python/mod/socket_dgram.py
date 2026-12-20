# SPDX-License-Identifier: MIT
import os, socket, tempfile
print(socket.SOCK_DGRAM)
for family, host in ((socket.AF_INET, "127.0.0.1"), (socket.AF_INET6, "::1")):
    a = socket.socket(family, socket.SOCK_DGRAM)
    b = socket.socket(family, socket.SOCK_DGRAM)
    a.bind((host, 0))
    b.bind((host, 0))
    a.settimeout(5)
    b.settimeout(5)
    print(a.type == socket.SOCK_DGRAM, a.getsockopt(socket.SOL_SOCKET, socket.SO_TYPE))
    print(b.sendto(b"ping", a.getsockname()))
    data, addr = a.recvfrom(100)
    print(data, addr[:2] == b.getsockname()[:2])
    b.connect(a.getsockname())
    print(b.send(b"pong"), a.recv(2))
    a.sendto(b"back", b.getsockname())
    print(b.recv(100))
    a.setblocking(False)
    try:
        a.recvfrom(10)
    except BlockingIOError as e:
        print("blocking", e.errno)
    a.settimeout(0.05)
    try:
        a.recv(10)
    except TimeoutError as e:
        print("timeout", e)
    a.close()
    b.close()
c = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
c.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
print(c.getsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST))
c.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 65536)
print(c.getsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF) >= 65536)
c.close()
with tempfile.TemporaryDirectory() as t:
    p, q = os.path.join(t, "a"), os.path.join(t, "b")
    with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as u, socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as v:
        u.bind(p)
        u.settimeout(5)
        v.sendto(b"anon", p)
        print(u.recvfrom(10))
        v.bind(q)
        v.sendto(b"named", p)
        print(u.recvfrom(10)[1] == q)
