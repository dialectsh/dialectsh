# SPDX-License-Identifier: MIT
# locks, conditions, semaphores and barriers between threads that sleep
import threading, time

start = time.time()
lock, total = threading.Lock(), 0


def add():
    global total
    for _ in range(50):
        with lock:
            seen = total
            if seen % 25 == 0:
                time.sleep(.001)
            total = seen + 1


def run(*jobs):
    threads = [threading.Thread(target=job) for job in jobs]
    for t in threads:
        t.start()
    for t in threads:
        t.join()


run(*[add] * 8)
print("lock", total)

room, box, taken = threading.Condition(), [], []


def put():
    for i in range(40):
        with room:
            room.wait_for(lambda: len(box) < 3)
            box.append(i)
            room.notify_all()


def take():
    for _ in range(40):
        with room:
            while not box:
                room.wait()
            taken.append(box.pop(0))
            room.notify_all()


run(put, take, put, take)
print("condition", sorted(taken) == sorted([*range(40)] * 2), box)

gate, inside, most = threading.Semaphore(2), 0, 0


def enter():
    global inside, most
    with gate:
        inside += 1
        most = max(most, inside)
        time.sleep(.01)
        inside -= 1


run(*[enter] * 7)
print("semaphore", most, inside)

barrier, order = threading.Barrier(4), []


def meet():
    for turn in range(3):
        barrier.wait()
        order.append(turn)
        barrier.wait()


run(*[meet] * 4)
print("barrier", order)
nested = threading.RLock()


def deep(n=5):
    with nested:
        if n:
            time.sleep(.001)
            deep(n - 1)


run(*[deep] * 3)
print("rlock", nested.acquire(blocking=False))
print(time.time() - start < 12)
