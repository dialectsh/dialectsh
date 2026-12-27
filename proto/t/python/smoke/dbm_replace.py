# SPDX-License-Identifier: MIT
# The index of a dbm.dumb file (.dir) is replaced whole, in the directory the file was opened in. Runs in an empty
# directory; argv: dialectsh.
import dbm.dumb, os, stat, subprocess, sys, time


def load(name):
    with dbm.dumb.open(name, "r") as db:
        return {k: db[k] for k in db.keys()}


def names():
    return sorted(n for n in os.listdir(".") if not n.endswith(".bak"))


def fill(name, **values):
    with dbm.dumb.open(name, "n") as db:
        for k, v in values.items():
            db[k] = v


os.mkdir("o")

# Another working directory before close(): the changes go to the file that was opened, not to its namesake there.
fill("o/s", other=b"OTHER")
fill("s", mine=b"first")
db = dbm.dumb.open("s", "c")
db["mine"], db["more"] = b"second", b"more"
os.chdir("o")
db.sync()
db["last"] = b"last"
db.close()
os.chdir("..")
print("chdir", load("s"), load("o/s"))
db = dbm.dumb.open("new", "n")
db["a"] = b"1"
os.chdir("o")
db.close()
os.chdir("..")
print("chdir, new", load("new"), os.path.exists("o/new.dir"))

# The index is gone, or another one, when the file is closed.
fill("gone", mine=b"first")
db = dbm.dumb.open("gone", "c", 0o600)
os.rename("gone.dir", "moved")
db["x"] = b"y"
db.close()
print("gone", load("gone"), oct(stat.S_IMODE(os.stat("gone.dir").st_mode)))
db = dbm.dumb.open("gone", "c")
os.rename("moved", "gone.dir")
db["x"] = b"z"
db.close()
print("replaced", load("gone"))

# A symbolic link stays one, and the file it leads to is the one that changes; its mode stays too.
os.mkdir("real")
fill("real/db", k=b"v")
os.chmod("real/db.dir", 0o640)
os.symlink("real/db.dat", "link.dat")
os.symlink("real/db.dir", "link.dir")
with dbm.dumb.open("link", "w") as db:
    db["k2"] = b"v2"
print("link", os.readlink("link.dir"), load("real/db"), oct(stat.S_IMODE(os.stat("real/db.dir").st_mode)))
print(names(), sorted(os.listdir("real")))

# Modes that let the program's own user do less: it has the file open.
for mode in (0o400, 0o200):
    db = dbm.dumb.open("mode", "n", mode)
    db["a"] = b"1"
    db.close()
    print(oct(mode), oct(stat.S_IMODE(os.stat("mode.dir").st_mode)))
    os.chmod("mode.dat", 0o600)
    os.chmod("mode.dir", 0o600)
    print(load("mode"))

# A directory that takes no new file: the index is written in place, a longer and a shorter one.
os.mkdir("fixed")
fill("fixed/s", a=b"1", b=b"2")
os.chmod("fixed", 0o555)
with dbm.dumb.open("fixed/s", "w") as db:
    db["a long name of a key"] = b"3"
print("fixed", load("fixed/s"))
with dbm.dumb.open("fixed/s", "w") as db:
    del db["a long name of a key"], db["a"]
print("fixed", load("fixed/s"), [n for n in os.listdir("fixed") if n.startswith(".")])
os.chmod("fixed", 0o755)

# Two handles, one after the other: the last to be written wins, with whole values.
with dbm.dumb.open("two", "n") as db:
    for k in "abc":
        db[k] = b"old" + k.encode() * 40
x = dbm.dumb.open("two", "c")
y = dbm.dumb.open("two", "c")
for k, v in ("a", b"X1"), ("b", b"X2" * 10), ("c", b"X3"):
    x[k] = v
    x.sync()
y["d"] = b"Y"
y.close()
print("y last", load("two") == {b"a": b"old" + b"a" * 40, b"b": b"old" + b"b" * 40, b"c": b"old" + b"c" * 40, b"d": b"Y"})
x["e"] = b"X4"
x.close()
print("x last", load("two"))
# (the same index as was read, but other values in the places it names)
y = dbm.dumb.open("two", "c")
with dbm.dumb.open("two", "c") as x:
    for v in b"V1", b"V2", b"V3", b"V4":
        x["a"] = v
        x.sync()
y["f"] = b"F"
y.close()
print("same index", load("two"))
x = dbm.dumb.open("two", "c")
fill("two", z=b"Z")
x["g"] = b"G"
x.close()
print("emptied meanwhile", load("two"))

# Another kind of file has the name of the index, or other files have the names of both: an error, and nothing changes.
def refused(what, change):
    fill("odd", a=b"1")
    db = dbm.dumb.open("odd", "w")
    db["b"] = b"2"
    change()
    try:
        db.close()
        print(what, "closed")
    except OSError as e:
        print(what, type(e).__name__, e.errno, e.filename)


def swap(name, make):
    os.rename(name, "saved")
    make(name)


refused("directory", lambda: swap("odd.dir", os.mkdir))
os.rmdir("odd.dir")
refused("fifo", lambda: swap("odd.dir", os.mkfifo))
os.unlink("odd.dir")
refused("dangling", lambda: swap("odd.dir", lambda name: os.symlink("nowhere", name)))
os.unlink("odd.dir")
os.rename("saved", "odd.dir")
print(load("odd"))


def another():
    for ext in ".dat", ".dir":
        os.rename("odd" + ext, "moved" + ext)
    fill("odd", other=b"O")


refused("another database", another)
print(load("odd"), load("moved"))
# (only .dat: the values are in the file that was open, and the index is the one for it)
refused("no values", lambda: os.rename("odd.dat", "saved"))
os.rename("saved", "odd.dat")
print(load("odd"))

# Two programs that write at the same time, each its own values under the same keys, and end at any moment: the file has
# the values of one of them.
writer = """
import dbm.dumb, sys
me = sys.argv[1].encode()
db = dbm.dumb.open("both", "c")
for n in range(1000):
    for i in range(12):
        db["k%d" % i] = (me + b"%d " % n) * ((i + n) * 90 % 700 + 1)
    db.sync()
    if n == 0:
        print("started", flush=True)
"""
bad = []
fill("both", k0=b"")
for turn in range(12):
    running = [subprocess.Popen([sys.argv[1], "--dialect", "python", "-c", writer, name], stdout=subprocess.PIPE)
               for name in "xy"]
    for p in running:
        p.stdout.readline()
    time.sleep(0.03 + turn * 0.0037)
    for p in running:
        p.kill()
        p.wait()
        p.stdout.close()
    try:
        got = load("both")
        first = got[b"k0"].split()[0]
        if got != {b"k%d" % i: (first + b" ") * ((i + int(first[1:])) * 90 % 700 + 1) for i in range(12)}:
            bad.append("mixed")
    except Exception as e:
        bad.append(repr(e))
print("both", len(bad), bad[:3])

# A program that writes one state after another, each with other keys and values. Whenever it is read, the index is
# there; whenever it is killed, the file has one state, whole.
writer = """
import dbm.dumb, time
def state(n):
    return {"k%d" % i: b"%d " % n * (i * 40 % 700 + 1) for i in range(n % 7, 40)}
db = dbm.dumb.open("live", "c")
n, end = 0, time.time() + 20
while time.time() < end:
    n += 1
    new = state(n)
    for k in list(db.keys()):
        if k.decode() not in new:
            del db[k]
    for k, v in new.items():
        db[k] = v
    if n % 5:
        db.sync()
    else:
        db.close()
        db = dbm.dumb.open("live", "c")
    if n == 2:
        print("started", flush=True)
"""


def whole(values):
    n = int(next(iter(values.values())).split()[0])
    return values == {b"k%d" % i: b"%d " % n * (i * 40 % 700 + 1) for i in range(n % 7, 40)}


bad = []
for turn in range(60):
    p = subprocess.Popen([sys.argv[1], "--dialect", "python", "-c", writer], stdout=subprocess.PIPE)
    p.stdout.readline()
    if turn < 10:
        for i in range(10):
            try:
                if not load("live"):
                    bad.append("read empty")
            except Exception as e:
                bad.append("read %r" % e)
    time.sleep(turn * 0.00037)
    p.kill()
    p.wait()
    p.stdout.close()
    try:
        if not whole(load("live")):
            bad.append("killed: mixed")
    except Exception as e:
        bad.append("killed: %r" % e)
print("live", len(bad), bad[:3])
