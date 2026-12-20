# SPDX-License-Identifier: MIT
"""Generators consumed by loops, early break and send."""
def g(n):
    try:
        for i in range(n):
            yield i
    finally:
        print("closed", n)
gen = g(3)
for x in gen:
    if x == 1:
        break
gen.close()
print(x)
total = 0
for x in g(4):
    total += x
print(total)
def nested():
    for i in range(2):
        for j in g(2):
            yield i, j
print(list(nested()))
def echo():
    v = yield 0
    while True:
        v = yield v * 2
e = echo()
next(e)
print([e.send(i) for i in range(3)])
it = iter(range(5))
for a in it:
    b = next(it, None)
    print(a, b)
print([x for x in (y * y for y in range(4)) if x])
