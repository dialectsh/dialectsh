# SPDX-License-Identifier: MIT
# threads that wait inside generators, nested calls and callbacks, also the main thread
import os, queue, subprocess, threading, time

start = time.time()


def lines(fd):
    with os.fdopen(fd) as f:
        for line in f:
            yield line.strip()


def numbered(source):
    for n, line in enumerate(source):
        yield f"{n}{line}"


def pair():
    r, w = os.pipe()

    def write():
        with os.fdopen(w, "w") as f:
            for c in "abc":
                time.sleep(.02)
                print(c, file=f, flush=True)
    threading.Thread(target=write).start()
    return r


results = queue.Queue()
threads = [threading.Thread(target=lambda: results.put(list(numbered(lines(pair()))))) for _ in range(4)]
for t in threads:
    t.start()
print("main", list(numbered(lines(pair()))))
for t in threads:
    t.join()
print([results.get() for _ in threads] == [["0a", "1b", "2c"]] * 4)


def slow(x):
    time.sleep(.01)
    return -x


out = []
threads = [threading.Thread(target=lambda: out.append(sorted([3, 1, 2], key=slow))) for _ in range(3)]
for t in threads:
    t.start()
print(sorted([5, 4, 6], key=slow))
for t in threads:
    t.join()
print(out)


def outputs():
    for n in range(3):
        yield subprocess.run(["sh", "-c", f"sleep .02; echo {n}"], capture_output=True, text=True).stdout.strip()


got = []
threads = [threading.Thread(target=lambda: got.append("".join(outputs()))) for _ in range(3)]
for t in threads:
    t.start()
print("".join(outputs()))
for t in threads:
    t.join()
print(got, time.time() - start < 12)
