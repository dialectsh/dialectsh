# SPDX-License-Identifier: MIT
import inspect as i

def sequence(n):
    yield i.getgeneratorstate(g)

g = sequence(3)
print(i.getgeneratorstate(g), i.getgeneratorlocals(g))
print(next(g), i.getgeneratorstate(g))
g.close()
print(i.getgeneratorstate(g), i.getgeneratorlocals(g))

async def work():
    return 2

async def stream():
    yield 1

c, a = work(), stream()
print(i.getcoroutinestate(c), i.getasyncgenstate(a))
c.close()
print(i.getcoroutinestate(c), i.getcoroutinelocals(c))
