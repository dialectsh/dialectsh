# SPDX-License-Identifier: MIT
# exceptions in threads: reported, given to the caller of a future, locks and files released on the way
import concurrent.futures, os, threading, time

seen = []
threading.excepthook = lambda info: seen.append((info.exc_type.__name__, str(info.exc_value), info.thread.name))
lock = threading.Lock()


def fail(n):
    with lock:
        time.sleep(.01)
        if n % 2:
            raise ValueError(n)


threads = [threading.Thread(target=fail, args=(n,), name=f"t{n}") for n in range(5)]
for t in threads:
    t.start()
for t in threads:
    t.join()
print(sorted(seen), lock.locked())

with concurrent.futures.ThreadPoolExecutor(3) as pool:
    futures = [pool.submit(divmod, 7, n) for n in range(3)]
    for f in futures:
        try:
            print(f.result())
        except ZeroDivisionError as e:
            print("caught", type(f.exception()).__name__, e)

r, w = os.pipe()
steps = []


def reader():
    try:
        with os.fdopen(r) as f:
            for line in f:
                steps.append(line.strip())
                if line == "bad\n":
                    raise KeyError("bad")
    except KeyError:
        steps.append("caught")
        raise
    finally:
        steps.append("finally")


t = threading.Thread(target=reader, name="reader")
t.start()
with os.fdopen(w, "w") as f:
    f.write("good\nbad\nnever\n")
t.join()
print(steps, seen[-1])


def leave():
    try:
        raise SystemExit(3)
    finally:
        seen.append("left")


t = threading.Thread(target=leave)
t.start()
t.join()
print(seen[-1], t.is_alive())
