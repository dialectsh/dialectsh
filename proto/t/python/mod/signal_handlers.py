# SPDX-License-Identifier: MIT
import signal as s
def handler(n, frame):
    print(n, frame is not None)
old = s.signal(s.SIGTERM, handler)
print(old == s.SIG_DFL, s.getsignal(s.SIGTERM) is handler)
s.raise_signal(s.SIGTERM)
s.signal(s.SIGTERM, old)
s.signal(s.SIGINT, s.default_int_handler)
try:
    s.raise_signal(s.SIGINT)
except KeyboardInterrupt:
    print("interrupted")
print(s.SIGKILL, s.SIGHUP, s.SIGUSR1, s.SIGCHLD, s.SIGPIPE)
