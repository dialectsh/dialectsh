# SPDX-License-Identifier: MIT
import resource
import select
import socket

limits = resource.getrlimit(resource.RLIMIT_NOFILE)
resource.setrlimit(resource.RLIMIT_NOFILE, limits)
assert limits == resource.getrlimit(resource.RLIMIT_NOFILE)

left, right = socket.socketpair()
try:
    print(left.getsockname(), left.getpeername())
    left.send(b"ping")
    print(select.select([right], [], [], 0)[0] == [right], right.recv(4))
    right.send(b"pong")
    print(left.recv(4))
    for arg in [[left] * 1200, [1024]]:
        try:
            select.select(arg, [], [], 0)
        except ValueError:
            print("limit")
finally:
    left.close()
    right.close()
