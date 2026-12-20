# SPDX-License-Identifier: MIT
import sys
for stream in (sys.stdin, sys.stdout, sys.stderr):
    print(stream.buffer.fileno() == stream.fileno(), stream.buffer.closed)
sys.stdout.flush()
print(sys.stdout.buffer.write(b"ok\n"))
