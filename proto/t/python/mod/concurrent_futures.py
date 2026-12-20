# SPDX-License-Identifier: MIT
from concurrent.futures import ThreadPoolExecutor, wait, as_completed, CancelledError
from threading import Event
gate = Event()
with ThreadPoolExecutor(max_workers=1) as pool:
    f = pool.submit(gate.wait)
    g = pool.submit(int, "bad")
    h = pool.submit(print, "cancelled")
    print(h.cancel())
    gate.set()
    print(f.result(), type(g.exception()).__name__)
    try:
        h.result()
    except CancelledError:
        print("cancelled")
    print(list(pool.map(pow, [2,3], [3,2])))
    fs = [pool.submit(abs, i) for i in (-4, -5)]
    values = []
    fs[0].add_done_callback(lambda f: values.append(f.result()))
    print(len(wait(fs).done), sorted(x.result() for x in as_completed(fs)))
print(values)
