# SPDX-License-Identifier: MIT
import queue
for cls in queue.Queue, queue.LifoQueue, queue.PriorityQueue:
    q = cls(maxsize=3)
    for x in 3, 1, 2:
        q.put(x)
    print(q.full(), q.qsize(), q.get(), q.get_nowait(), q.get(), q.empty())
    try:
        q.get_nowait()
    except queue.Empty:
        print("empty")
