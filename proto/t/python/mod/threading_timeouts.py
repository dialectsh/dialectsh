# SPDX-License-Identifier: MIT
import threading as t
import queue
import time

gate = t.Event()
worker = t.Thread(target=gate.wait)
worker.name = "blocked"
worker.daemon = True
worker.start()
worker.join(0)
print(worker.name, worker.daemon, worker.is_alive())
gate.set()
worker.join()
print(worker.is_alive())
with t.Condition() as acquired:
    print(acquired)
condition = t.Condition()
with condition:
    print(condition.wait(0))
lock = t.Lock()
with lock:
    print(lock.acquire(timeout=0))
try:
    lock.acquire(False, 0)
except ValueError:
    print("invalid")
print(lock.locked())
s = t.BoundedSemaphore()
try:
    s.release()
except ValueError:
    print("bounded")
b = t.Barrier(2)
try:
    b.wait(0)
except t.BrokenBarrierError:
    print(b.broken)
b.reset()
print(b.broken)
for cls in (queue.Queue, queue.PriorityQueue, queue.LifoQueue):
    q = cls(1)
    q.put(False)
    try:
        q.put(1, timeout=0)
    except queue.Full:
        print(q.get_nowait())
seen = []
t.excepthook = lambda args: seen.append((args.thread.name, args.exc_type.__name__))
def fail():
    time.sleep(0)
    raise ValueError()
w = t.Thread(target=fail, name="oops")
w.start()
w.join()
print(seen)
