# SPDX-License-Identifier: MIT
import threading
l = threading.local()
l.__dict__.setdefault("stack", []).append(1)
l.x = 5
print(l.stack, l.x, sorted(l.__dict__))
def w():
    print(hasattr(l, "x"), l.__dict__)
    l.x = 9
t = threading.Thread(target=w); t.start(); t.join()
print(l.x)
del l.x
print(hasattr(l, "x"))
