# SPDX-License-Identifier: MIT
import signal
import time

timer = signal.ITIMER_REAL
seen = []


def tick(number, frame):
    seen.append(number == signal.SIGALRM)
    signal.setitimer(timer, 0)
    raise RuntimeError("interrupted")


old = signal.signal(signal.SIGALRM, tick)
print(signal.setitimer(timer, 0.01, 0.05))
try:
    time.sleep(0.5)
except RuntimeError as err:
    print(err)
finally:
    signal.signal(signal.SIGALRM, old)
print(seen, signal.getitimer(timer))
for value in (-1, float("nan"), "1"):
    try:
        signal.setitimer(timer, value)
    except (ValueError, TypeError, signal.ItimerError) as err:
        print(type(err).__name__)
