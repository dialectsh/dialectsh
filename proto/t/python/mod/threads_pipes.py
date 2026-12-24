# SPDX-License-Identifier: MIT
# a pipeline of threads, each between two pipes; the first writes far more than a pipe holds
import os, threading, time

start = time.time()
ends = [os.pipe() for _ in range(4)]


def stage(source, target, change):
    with os.fdopen(source, "rb") as r, os.fdopen(target, "wb") as w:
        for line in r:
            w.write(change(line))


def feed(target):
    with os.fdopen(target, "wb") as w:
        for i in range(3000):
            w.write(b"%d %s\n" % (i, b"x" * 100))


threads = [threading.Thread(target=feed, args=(ends[0][1],))]
changes = [bytes.upper, lambda line: line if int(line.split()[0]) % 3 else b"", lambda line: line.split()[0] + b"\n"]
for n, change in enumerate(changes):
    threads.append(threading.Thread(target=stage, args=(ends[n][0], ends[n + 1][1], change)))
for t in threads:
    t.start()
with os.fdopen(ends[3][0], "rb") as last:
    got = [int(line) for line in last]
for t in threads:
    t.join()
print(len(got), got[:4], got == [i for i in range(3000) if i % 3])
print(time.time() - start < 12)
