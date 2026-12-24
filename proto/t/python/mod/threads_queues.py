# SPDX-License-Identifier: MIT
# producers and consumers with every queue
import queue, threading, time

start = time.time()
q, got = queue.Queue(maxsize=4), []


def produce(n):
    for i in range(30):
        q.put((n, i))


def consume():
    while (item := q.get()) is not None:
        got.append(item)
        q.task_done()
    q.task_done()


makers = [threading.Thread(target=produce, args=(n,)) for n in range(3)]
users = [threading.Thread(target=consume) for _ in range(4)]
for t in makers + users:
    t.start()
for t in makers:
    t.join()
for _ in users:
    q.put(None)
q.join()
for t in users:
    t.join()
print(len(got), sorted(got) == [(n, i) for n in range(3) for i in range(30)], q.empty())

for kind in queue.PriorityQueue, queue.LifoQueue, queue.SimpleQueue:
    q = kind()
    late = threading.Thread(target=lambda: (time.sleep(.05), [q.put(x) for x in (3, 1, 2)]))
    late.start()
    first = q.get(timeout=5)
    late.join()
    print(kind.__name__, first in (1, 2, 3), sorted([first, q.get(), q.get()]))
    waited = time.time()
    try:
        q.get(timeout=.2)
    except queue.Empty:
        print("Empty", .19 < time.time() - waited < 4)
q = queue.Queue(1)
q.put(0)
try:
    q.put(1, timeout=.1)
except queue.Full:
    print("Full")
print(time.time() - start < 12)
