# SPDX-License-Identifier: MIT
# A program that has loaded threading, or whose threads have ended, writes and starts children as fast as before
import os, subprocess, time

null = open(os.devnull, "w")


def cost(job):
    best = 1e9
    for _ in range(15):
        start = time.process_time()
        job()
        best = min(best, time.process_time() - start)
    return best


def writes():
    for _ in range(4000):
        null.write("x\n")


def reads():
    r, w = os.pipe()
    for _ in range(2000):
        os.write(w, b"x")
        os.read(r, 1)
    os.close(r)
    os.close(w)


def quick(times=20):
    best = 1e9
    for _ in range(times):
        start = time.time()
        subprocess.run(["sleep", ".02"])
        best = min(best, time.time() - start)
    return best


before = cost(writes), cost(reads), quick()
import threading
t = threading.Thread(target=writes)
t.start()
t.join()
# (measured again when it seems slower: on a busy machine the processor's speed changes meanwhile)
after = [1e9] * 3
for _ in range(8):
    after = [min(pair) for pair in zip(after, (cost(writes), cost(reads), quick()))]
    result = [b < a * 1.45 for a, b in zip(before, after)]
    if all(result): break
    time.sleep(.3)
print(result)
