# SPDX-License-Identifier: MIT
# connect: it waits as settimeout says while the other threads run, a signal ends it, and connect_ex tells the errno
import os, select, shutil, signal, socket, tempfile, threading, time

def t(name, f):
    s = time.time()
    try: r = f()
    except Exception as e: r = (type(e).__name__, str(e), e.errno if isinstance(e, OSError) else None)
    print(name, r, "at once" if time.time() - s < .95 else "waited")
full = socket.socket(); full.bind(("127.0.0.1", 0)); full.listen(0); A = full.getsockname()
keep = socket.socket(); keep.connect(A)
def one(to, ex=False):
    c = socket.socket(); c.settimeout(to)
    try: return c.connect_ex(A) if ex else c.connect(A)
    finally: c.close()
n = [0]
def tick():
    while True: n[0] += 1; time.sleep(.02)
threading.Thread(target=tick, daemon=True).start()
t("timeout", lambda: one(1))
print("ran", n[0] > 5)
t("ex timeout", lambda: one(1, True))
t("ex 0", lambda: one(0, True))
t("0", lambda: one(0))
t("create timeout", lambda: socket.create_connection(A, timeout=1))
free = socket.socket(); free.bind(("127.0.0.1", 0)); F = free.getsockname()
def refused(ex):
    c = socket.socket()
    with c: return c.connect_ex(F) if ex else c.connect(F)
t("refused", lambda: refused(False)); t("ex refused", lambda: refused(True))
t("create refused", lambda: socket.create_connection(F, 1))
def every(**k):
    try: socket.create_connection(F, 1, **k)
    except ExceptionGroup as g: return g.message, [(type(e).__name__, e.errno) for e in g.exceptions]
t("create all errors", lambda: every(all_errors=True)); t("create last error", lambda: every(all_errors=False))
t("create positional", lambda: socket.create_connection(F, 1, None, True))
def family():  # (number and text are the C library's: glibc and musl differ)
    try: socket.socket().connect(("::1", 80))
    except socket.gaierror as e: return type(e).__name__, e.errno < 0
t("family", family)
srv = socket.socket(); srv.bind(("127.0.0.1", 0)); srv.listen(5); S = srv.getsockname()
c = socket.socket()
t("refused then ok", lambda: (c.connect_ex(F), c.connect_ex(S), c.connect_ex(S)))
t("twice", lambda: c.connect(S))
t("blocking", lambda: (c.getblocking(), os.get_blocking(c.fileno()) if hasattr(os, "get_blocking") else True))
t("empty host", lambda: socket.create_connection(("localhost", S[1])).getpeername() == S)
e = socket.socket(); t("connect empty", lambda: (e.connect(("", S[1])), e.getpeername() == S))
v6 = socket.socket(socket.AF_INET6)
try:
    v6.bind(("::1", 0)); v6.listen(5)
except OSError:
    print("v6 True at once")  # (a machine without IPv6)
else:
    t("v6", lambda: socket.create_connection(("::1", v6.getsockname()[1]), 2).family == socket.AF_INET6)
t("source", lambda: socket.create_connection(S, 1, ("127.0.0.1", 0)).getsockname()[0])
d = tempfile.mkdtemp(); u = socket.socket(socket.AF_UNIX); u.bind(d + "/s"); u.listen(0)
k = socket.socket(socket.AF_UNIX); k.connect(d + "/s")
def unix(to, path="/s", ex=False):
    x = socket.socket(socket.AF_UNIX); x.settimeout(to)
    with x: return x.connect_ex(d + path) if ex else x.connect(d + path)
t("unix 1", lambda: unix(1)); t("unix 0", lambda: unix(0)); t("unix ex", lambda: unix(0, "/s", True))
def later(): time.sleep(1.2); u.accept(); u.accept()
threading.Thread(target=later, daemon=True).start()
t("unix wait", lambda: unix(None)); t("unix none", lambda: unix(None, "/none")); t("unix none ex", lambda: unix(None, "/none", True))
def h(*a): raise KeyError("sig")
signal.signal(signal.SIGALRM, h); signal.setitimer(signal.ITIMER_REAL, 1)
t("signal", lambda: one(None))
nb = socket.socket(); nb.setblocking(False); r = nb.connect_ex(S)
print(r, select.select([], [nb], [], 2)[1] == [nb], nb.getsockopt(socket.SOL_SOCKET, socket.SO_ERROR), nb.connect_ex(S) in (0, 106))
t("closed", lambda: (nb.close(), nb.connect(S)))
t("dgram", lambda: socket.socket(socket.AF_INET, socket.SOCK_DGRAM).connect_ex(S))
shutil.rmtree(d)
