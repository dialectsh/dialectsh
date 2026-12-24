# SPDX-License-Identifier: MIT
# timers and the order in which sleeping threads wake
import threading, time

start = time.time()
order = []
timers = [threading.Timer(n / 10, order.append, args=(n,)) for n in (3, 1, 2)]
for t in timers:
    t.start()
gone = threading.Timer(.15, order.append, args=("cancelled",))
gone.start()
gone.cancel()
for t in timers + [gone]:
    t.join()
print(order, .29 < time.time() - start < 5)

woke = []


def sleeper(n):
    time.sleep(n / 20)
    woke.append(n)


threads = [threading.Thread(target=sleeper, args=(n,)) for n in (5, 2, 4, 1, 3)]
for t in threads:
    t.start()
for t in threads:
    t.join()
print(woke)
local = threading.local()


def own(n):
    local.x = n
    time.sleep(.02)
    woke.append(local.x == n)


woke.clear()
threads = [threading.Thread(target=own, args=(n,)) for n in range(4)]
for t in threads:
    t.start()
for t in threads:
    t.join()
print(woke, hasattr(local, "x"))
