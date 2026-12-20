# SPDX-License-Identifier: MIT
import socket
with open('/proc/sys/kernel/hostname') as f:
    print(socket.gethostname() == f.read().rstrip('\n'))
