# SPDX-License-Identifier: MIT
import threading as t, queue, time, _thread
q = queue.Queue(1)
gate = t.Event()
local = t.local()
local.x = 1
bar = t.Barrier(2)
cv = t.Condition()
def work(a, *, b):
    with cv:
        local.x = a + b
        gate.set()
        cv.wait_for(lambda: ready)
    bar.wait()
    for x in [local.x, t.current_thread().name]:
        q.put(x)
    q.join()
ready = False
w = t.Thread(target=work, args=(2,), kwargs=dict(b=3), name="worker")
print(w.ident, w.is_alive())
w.start()
gate.wait()
print(w.is_alive(), w in t.enumerate(), w.native_id is not None, local.x)
with cv:
    ready = True
    cv.notify_all()
bar.wait()
for i in range(2):
    print(q.get(timeout=1))
    q.task_done()
w.join()
print(w.is_alive(), t.main_thread() is t.current_thread())
for lock in [t.Lock(), t.RLock(), t.BoundedSemaphore(), _thread.allocate_lock()]:
    with lock:
        if lock.acquire(False):
            print("recursive")
            lock.release()
        else:
            print("held")
gate.clear()
timer = t.Timer(0.001, gate.set)
timer.start()
print(gate.wait(1))
timer.join()
gate.clear()
_thread.start_new_thread(gate.set, ())
print(gate.wait(1))
try:
    queue.SimpleQueue().get(timeout=0)
except queue.Empty:
    print("empty")
t.Thread(target=lambda: (time.sleep(0), print("exit"))).start()
