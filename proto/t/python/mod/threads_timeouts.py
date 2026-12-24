# SPDX-License-Identifier: MIT
# every wait with a time limit ends then, while other threads run
import select, socket, threading, time

stop = threading.Event()
turns = [0] * 3


def busy(n):
    while not stop.is_set():
        turns[n] += 1
        time.sleep(.01)


others = [threading.Thread(target=busy, args=(n,)) for n in range(3)]
for t in others:
    t.start()


def timed(name, call):
    for _ in range(9):  # (a busy machine can be late once, not each time)
        start = time.time()
        try:
            result = call()
        except OSError as e:
            result = type(e).__name__
        took = time.time() - start
        if took < .3:
            break
    print(name, result, "in time" if .19 <= took < .3 else took)


held, cond = threading.Lock(), threading.Condition()
held.acquire()
a, b = socket.socketpair()
a.settimeout(.2)


def cond_wait():
    with cond:
        return cond.wait(.2)


timed("sleep", lambda: time.sleep(.2))
timed("join", lambda: others[0].join(.2))
timed("event", lambda: threading.Event().wait(.2))
timed("lock", lambda: held.acquire(timeout=.2))
timed("condition", cond_wait)
timed("semaphore", lambda: threading.Semaphore(0).acquire(timeout=.2))
timed("recv", lambda: a.recv(1))
timed("select", lambda: select.select([a], [], [], .2))
listener = socket.create_server(("127.0.0.1", 0))
listener.settimeout(.2)
timed("accept", listener.accept)
u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
u.bind(("127.0.0.1", 0))
u.settimeout(.2)
timed("recvfrom", lambda: u.recvfrom(9))
print("they ran", all(n > 9 for n in turns))
stop.set()
for t in others:
    t.join()
print(threading.active_count())
