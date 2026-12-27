# SPDX-License-Identifier: MIT
# One dbm.dumb file in several programs, handles and threads: what is read and what stays is always one whole state.
# Runs in an empty directory; argv: dialectsh.
import dbm.dumb, os, signal, subprocess, sys, threading, time


def load(name, flag="r"):
    with dbm.dumb.open(name, flag) as db:
        return {k: db[k] for k in db.keys()}


def python(text, *args):
    return subprocess.Popen([sys.argv[1], "--dialect", "python", "-c", text, *args], stdout=subprocess.PIPE)


def end(p):
    p.kill()
    p.wait()
    p.stdout.close()


def locked(name, seconds):
    """Another program that holds the lock on the file for that long."""
    p = subprocess.Popen([sys.argv[1], "--dialect", "lua", "-c", """
        local fd = vp.open("%s.dat", "rw")
        vp.write(1, vp.outputlock(fd, true) and "held\\n" or "not held\\n")
        vp.sleep(%g)""" % (name, seconds)], stdout=subprocess.PIPE)
    if p.stdout.readline() != b"held\n":
        print("no lock")
    return p


# A program that writes state after state. Another one opens the file, changes a key of its own and closes it: it writes
# back what it read. A third one only reads.
writer = """
import dbm.dumb, time
db = dbm.dumb.open("live", "c")
end, n = time.time() + 20, 0
while time.time() < end:
    n += 1
    for i in range(12):
        db["k%d" % i] = b"%d " % n * ((i + n) * 90 % 700 + 1)
    db.sync()
    if n == 2:
        print("started", flush=True)
"""


def whole(values):
    values.pop(b"own", None)
    n = int(values[b"k0"].split()[0])
    return values == {b"k%d" % i: b"%d " % n * ((i + n) * 90 % 700 + 1) for i in range(12)}


p = python(writer)
p.stdout.readline()
bad, opens, stop = [], 0, time.time() + 2
while opens < 6 or time.time() < stop:
    if not whole(load("live")):
        bad.append("read")
    with dbm.dumb.open("live", "c") as db:
        db["own"] = b"%d" % opens
        if not whole({k: db[k] for k in db.keys()}):
            bad.append("opened")
    opens += 1
    if not whole(load("live")):
        bad.append("written back")
end(p)
print("live", bad[:3])

# Two programs that make the same file.
bad = []
for turn in range(5):
    both = [python("""
import dbm.dumb, sys
with dbm.dumb.open("made%s" % sys.argv[1], "c") as db:
    db[sys.argv[2]] = b"v" * 600
""", str(turn), name) for name in "xy"]
    codes = [p.wait() for p in both]
    for p in both:
        p.stdout.close()
    got = load("made%d" % turn)
    if codes != [0, 0] or not got or any(v != b"v" * 600 for v in got.values()):
        bad.append((codes, got))
print("made", bad)

# Two open handles that take turns: the file does not grow with every turn.
with dbm.dumb.open("turns", "n") as db:
    for i in range(100):
        db["k%d" % i] = b"x" * 1000
size = os.path.getsize("turns.dat")
a, b = dbm.dumb.open("turns", "c"), dbm.dumb.open("turns", "c")
for n in range(200):
    a["a"] = b"%d" % n * 200
    a.sync()
    b["b"] = b"%d" % n * 300
    b.sync()
a.close()
b.close()
print("turns", os.path.getsize("turns.dat") < 4 * size, len(load("turns")))

# One handle in two threads: close() waits for the sync() that waits for another program.
with dbm.dumb.open("one", "n") as db:
    db["a"] = b"1"
db = dbm.dumb.open("one", "c")
db["x"] = b"important"
p = locked("one", 0.5)
said = []


def sync():
    try:
        db.sync()
        said.append("synced")
    except Exception as e:
        said.append(repr(e))


t = threading.Thread(target=sync)
t.start()
time.sleep(0.1)
db["y"] = b"later"
db.close()
t.join()
print("threads", said, load("one"))
end(p)


# A close() that is interrupted while it waits: the handle keeps its changes, and close() can be called again.
class Alarm(Exception):
    pass


def alarm(*_):
    try:
        db.sync()
    except RuntimeError as e:
        print("reentrant", type(e).__name__)
    raise Alarm


signal.signal(signal.SIGALRM, alarm)
db = dbm.dumb.open("one", "c")
db["z"] = b"kept"
p = locked("one", 20)
signal.setitimer(signal.ITIMER_REAL, 0.2)
try:
    db.close()
    print("closed")
except Alarm:
    print("interrupted", db["z"], b"z" in load("one"))
end(p)
db.close()
print("again", load("one"))
