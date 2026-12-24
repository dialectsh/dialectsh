# SPDX-License-Identifier: MIT
# What one call writes to a file stays in one piece when several threads write to it
import io, os, signal, socket, subprocess, sys, threading, time

BIG = 90000


def slowly(fd, out):
    while data := os.read(fd, 4096):
        out.append(data)
        if len(out) % 16 == 0:
            time.sleep(.0005)


def together(jobs):
    threads = [threading.Thread(target=job) for job in jobs]
    for t in threads:
        t.start()
    for t in threads:
        t.join()


def whole(name, make, write, main=False):
    """three threads (and the main one) write lines of one letter into a pipe that is read slowly"""
    r, w = os.pipe()
    f, out = make(w), []
    reader = threading.Thread(target=slowly, args=(r, out))
    reader.start()

    def lines(c):
        for _ in range(3):
            write(f, c * BIG + "\n")
    threads = [threading.Thread(target=lines, args=(c,)) for c in "abc"]
    for t in threads:
        t.start()
    if main:
        lines("m")
    for t in threads:
        t.join()
    f.flush()
    f.close()
    reader.join()
    os.close(r)
    got = b"".join(out).split(b"\n")
    print(name, len(got) - 1, sum(len(set(line)) != 1 or len(line) != BIG for line in got[:-1]), got[-1])


def text(fd):
    return os.fdopen(fd, "w")


def binary(fd):
    return os.fdopen(fd, "wb")


def in_generator(f, s):
    def steps():
        f.write(s)
        yield
    for _ in steps():
        pass


whole("text", text, lambda f, s: f.write(s))
whole("binary", binary, lambda f, s: f.write(s.encode()))
whole("print", text, lambda f, s: print(s, end="", file=f, flush=True))
whole("writelines", text, lambda f, s: f.writelines([s]))
whole("wrapper", lambda fd: io.TextIOWrapper(binary(fd)), lambda f, s: f.write(s))
whole("with the main thread", text, lambda f, s: f.write(s), True)
whole("in generators", text, in_generator, True)

p = subprocess.Popen(["cat"], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
out = []
reader = threading.Thread(target=slowly, args=(p.stdout.fileno(), out))
reader.start()
together([lambda c=c: [p.stdin.write(c * BIG + b"\n") for _ in range(3)] for c in (b"a", b"b", b"c")])
p.stdin.close()
reader.join()
print("child", p.wait(), sorted({(len(line), len(set(line))) for line in b"".join(out).split(b"\n")}))

a, b = socket.socketpair()
f, out = a.makefile("wb"), []
reader = threading.Thread(target=lambda: [out.append(x) for x in iter(lambda: b.recv(5000), b"")])
reader.start()
together([lambda c=c: [f.write(c * BIG + b"\n") for _ in range(3)] for c in (b"a", b"b", b"c")])
f.close()
a.close()
reader.join()
print("socket file", sorted({(len(line), len(set(line))) for line in b"".join(out).split(b"\n")}))

# closing waits for the write of another thread
r, w = os.pipe()
f, out = text(w), []
writer = threading.Thread(target=f.write, args=("w" * BIG * 3,))
writer.start()
time.sleep(.05)
reader = threading.Thread(target=slowly, args=(r, out))
reader.start()
f.close()
writer.join()
reader.join()
print("closed", len(b"".join(out)), f.closed)
os.close(r)

# a write that fails ends for every thread, and the file still closes
r, w = os.pipe()
f, errors = binary(w), []


def failing():
    try:
        f.write(b"x" * BIG * 3)
    except BrokenPipeError as e:
        errors.append(e.errno)


threads = [threading.Thread(target=failing) for _ in range(3)]
for t in threads:
    t.start()
time.sleep(.05)
os.close(r)
for t in threads:
    t.join()
print(errors)
try:
    f.close()
except BrokenPipeError:
    pass
print(f.closed)


# a signal's handler prints while a write of the program waits for room: after it, and nothing stops
# (a print is one write here and two in CPython: see smoke/print_lines.py)
CHILD = """
import signal, sys, threading
if sys.argv[1] == "thread":
    stop = threading.Event()
    threading.Thread(target=stop.wait, daemon=True).start()
def handler(*a):
    if sys.argv[2] == "raise": raise KeyError("stopped")
    print("handler")
signal.signal(signal.SIGUSR1, handler)
print("ready", file=sys.stderr, flush=True)
try: sys.stdout.write("m" * 300000)
except KeyError as e: print(e, file=sys.stderr)
print("end", file=sys.stderr)
"""
for thread in "thread", "none":
    for what in "print", "raise":
        p = subprocess.Popen([sys.executable, "-c", CHILD, thread, what], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        p.stderr.readline()
        time.sleep(.2)
        p.send_signal(signal.SIGUSR1)
        time.sleep(.2)
        out, err = p.communicate()
        print(thread, what, out[-20:] if what == "print" else out.strip(b"m") in (b"", b"\n"), err, p.returncode)
